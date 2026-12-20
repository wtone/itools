import AppKit
import SwiftUI
import IToolsCore

enum PermissionFlowSmokeChecks {
    private final class TestKeys: HotKeyRegistering {
        var blocked: KeyChord?
        func register(_ id: UInt32, key: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> OSStatus {
            blocked?.key == key && blocked?.carbonModifiers == modifiers ? -1 : noErr
        }
        func unregister(_ id: UInt32) {}
    }

    static func run(destination: URL) throws {
        let name = "iTools 0.19.1 arm64"
        let volume = URL(fileURLWithPath: "/Volumes/" + name, isDirectory: true)
        func location(_ app: URL, readOnly: Bool, link: String? = "/Applications") -> PermissionLocation {
            .init(application: app, volume: volume, name: name, readOnly: readOnly, applicationsLink: link)
        }
        let diskApp = volume.appendingPathComponent("iTools.app")
        let installed = location(URL(fileURLWithPath: "/Applications/iTools.app"), readOnly: false)
        let installer = location(diskApp, readOnly: true)
        guard installer.isInstaller, !installed.isInstaller, !location(diskApp, readOnly: false).isInstaller,
              !location(diskApp, readOnly: true, link: nil).isInstaller,
              !location(volume.appendingPathComponent("Tools/iTools.app"), readOnly: true).isInstaller else {
            throw UserFacingError("Smoke: installer copy misidentified")
        }
        let disk = PermissionCenter(location: installer)
        disk.readStatus = { (false, false, false, .denied) }
        let warning = PermissionHelpView(center: disk, english: false)
        for kind in [PermissionKind.accessibility, .screen] {
            disk.prepare(kind, operation: "", next: nil, afterRestart: false)
            guard disk.reviewInstallation, !disk.canOpenSettingsDirectly, disk.dragPanel == nil,
                  warning.mainAction == "在访达中显示", warning.steps.count == 3,
                  warning.steps[0].contains("拖到「应用程序」"), warning.steps[1].contains("退出 iTools"),
                  warning.steps[2].contains("打开「应用程序」") else {
                throw UserFacingError("Smoke: missing install steps before permission request")
            }
        }
        try ShortcutSmokeChecks.export(warning, size: PermissionHelpView.size, name: "permission-installer", destination: destination)
        let center = PermissionCenter(location: installed)
        center.readStatus = { (false, false, false, .denied) }
        center.prepare(.screen, operation: PermissionReturn.text.operation, next: .text, afterRestart: true)
        guard center.canOpenSettingsDirectly, !center.reviewInstallation else {
            throw UserFacingError("Smoke: installed app was diverted to installer help")
        }
        print("PASS: installer warning precedes Settings and drag, installed and writable copies keep the usual flow")

        let keys = TestKeys(), shortcuts = ShortcutManager(hotKeys: keys)
        shortcuts.preferences.reset()
        shortcuts.start()
        defer { shortcuts.stop() }
        center.shortcuts = shortcuts
        var resumed: [PermissionReturn] = []
        center.onContinue = { step, _ in resumed.append(step) }
        center.readStatus = { (false, false, true, .denied) }
        center.refresh()
        let guide = PermissionHelpView(center: center, english: false)
        func check(_ message: String) throws {
            guard resumed.isEmpty, center.requestedStep == .text, center.nextStep == .capture,
                  let hint = guide.hint, hint.contains(message), hint.contains("切回原窗口"),
                  hint.contains("右键点击菜单栏"), hint.contains("屏幕文字识别") else {
                throw UserFacingError("Smoke: OCR restart hint missing " + message)
            }
        }
        try check("⌥⇧T")
        let custom = KeyChord(38, 15)
        guard shortcuts.set(custom, for: "quick.ocr") == nil else { throw UserFacingError("Smoke: custom OCR binding") }
        try check(custom.display)
        try ShortcutSmokeChecks.export(guide, size: PermissionHelpView.size, name: "permission-ocr-restart", destination: destination)
        keys.blocked = custom
        shortcuts.rebuild()
        try check("快捷键冲突")
        guard guide.hint?.contains(custom.display) == false, shortcuts.set(nil, for: "quick.ocr") == nil else {
            throw UserFacingError("Smoke: conflicting shortcut recommended")
        }
        try check("快捷键未设置")
        center.continueTask()
        guard resumed == [.capture] else { throw UserFacingError("Smoke: restart replayed screen selection") }
        center.prepare(.screen, operation: PermissionReturn.text.operation, next: .text, afterRestart: false)
        guard guide.mainAction == "继续框选文字" else { throw UserFacingError("Smoke: missing explicit OCR continuation") }
        center.continueTask()
        guard resumed == [.capture, .text] else { throw UserFacingError("Smoke: original OCR request lost") }
        print("PASS: OCR restart shows default, changed, conflicting or unset binding plus menu fallback without automatic capture")
    }
}
