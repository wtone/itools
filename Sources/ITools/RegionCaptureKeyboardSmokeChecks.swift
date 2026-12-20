import AppKit
import IToolsCore

enum RegionCaptureKeyboardSmokeChecks {
    static func run() throws {
        let image = try RegionCaptureSmokeChecks.syntheticImage(width: 1600, height: 1200)
        let displays = [CaptureDisplayGeometry(id: 11, frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 2),
                        CaptureDisplayGeometry(id: 22, frame: CGRect(x: -800, y: 80, width: 800, height: 600), scale: 2)]
        let windows = RegionCaptureController.makeWindows(displays: displays, snapshots: [image, image])
        defer { windows.forEach { $0.close() } }
        let window = windows[1], view = window.contentView as! RegionCaptureWorkspace
        let first = CGRect(x: 100, y: 100, width: 240, height: 130)
        let second = CGRect(x: 40, y: 80, width: 320, height: 180)
        view.windowCandidates = [first, second]
        var completed: [CaptureDisposition] = [], cancelled = false, activated = false
        view.onActivate = { activated = true }
        view.onComplete = { completed.append($0) }
        view.onCancel = { cancelled = true }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                            isARepeat: repeating, keyCode: code)!
        }
        func value() -> String { view.accessibilityValue() as? String ?? "" }
        guard view.handleCaptureShortcut(key(49)), value().contains("屏幕 2，第 1 个窗口，共 2 个"),
              view.handleCaptureShortcut(key(123)), value().contains("第 2 个窗口"),
              view.handleCaptureShortcut(key(125)), value().contains("第 1 个窗口"),
              view.handleCaptureShortcut(key(124)), value().contains("第 2 个窗口"),
              view.selection == nil, completed.isEmpty else {
            throw UserFacingError("Smoke: keyboard window cycling did not wrap or report the screen and candidate")
        }
        guard view.handleCaptureShortcut(key(36)), activated, !view.windowPickMode, view.selection == second,
              view.handleCaptureShortcut(key(36, repeating: true)), completed.isEmpty,
              view.handleCaptureShortcut(key(124, .command)),
              value().contains("屏幕 2，选区宽 641 像素，高 360 像素"),
              view.selectedDocument()?.image?.size == CGSize(width: 641, height: 360),
              view.handleCaptureShortcut(key(76)), completed == [.saveAndCopy] else {
            throw UserFacingError("Smoke: keyboard window selection, native edge size or separate Return confirmation failed")
        }
        view.reselect()
        view.keyDown(with: key(49))
        view.keyDown(with: key(126))
        view.keyDown(with: key(36))
        view.keyDown(with: key(53))
        guard cancelled, view.selection == second, completed == [.saveAndCopy] else {
            throw UserFacingError("Smoke: Escape delivered the keyboard selection")
        }
        view.reselect()
        view.windowCandidates = []
        guard view.handleCaptureShortcut(key(49)), value().contains("没有可选窗口"),
              view.handleCaptureShortcut(key(125)), view.handleCaptureShortcut(key(36)),
              view.selection == nil, completed == [.saveAndCopy] else {
            throw UserFacingError("Smoke: keyboard capture selected a missing window")
        }
        print("PASS: keyboard cycles frozen windows, selects #2 on display 2, exposes adjusted 641 × 360 px, separate confirmation, Escape and empty display")
    }
}
