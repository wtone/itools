import AppKit
import IToolsCore

enum ClipboardSelectedImageSmokeChecks {
    static func run() throws {
        let model = AppModel()
        let controller = ClipboardPanelController(model: model)
        func image(width: Int) throws -> ClipEntry {
            let sample = try RegionCaptureSmokeChecks.syntheticImage(width: width, height: 140)
            let data = NSBitmapImageRep(cgImage: sample).representation(using: .png, properties: [:])!
            return ClipEntry(kind: .image, text: "图片 \(width)", source: "fixture",
                             payload: [.init(type: NSPasteboard.PasteboardType.png.rawValue, data: data)])
        }
        let a = try image(width: 360), b = try image(width: 580)
        model.clipboard.entries = [a, b]
        let stamp = NSPasteboard.general.changeCount
        func event(_ key: UInt16, _ flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) -> NSEvent {
            let text = key == 49 ? " " : key == 17 ? "t" : ""
            return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                   windowNumber: controller.panel.windowNumber, context: nil, characters: text,
                                   charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: key)!
        }
        for layout in ClipboardLayout.allCases {
            model.clipboardPanel.layout = layout
            controller.toggle()
            defer {
                model.capture.pins.forEach { $0.close() }
                controller.close()
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            guard let content = controller.panel.contentView, controller.state.selectedID == a.id,
                  controller.handle(event(layout == .horizontal ? 124 : 125)) == nil, controller.state.selectedID == b.id,
                  let hovered = ClipboardImageTarget.image(in: content, matching: { $0.id == a.id }) else {
                throw UserFacingError("Smoke: missing \(layout) image A or keyboard selection B")
            }
            let frame = controller.panel.convertFromScreen(hovered.frame)
            let point = CGPoint(x: frame.midX, y: frame.midY)
            guard controller.handle(event(17, .command), mouseLocation: point) == nil,
                  model.capture.pins.map({ $0.image.size.width }) == [580] else {
                throw UserFacingError("Smoke: ⌘T pinned the pointer image instead of selection B")
            }
            let action = controller.content().pinSelectedImage
            action(a.id)
            action(b.id)
            _ = controller.handle(event(17, .command, repeatKey: true), mouseLocation: point)
            guard controller.handle(event(49), mouseLocation: point) == nil,
                  model.capture.pins.map({ $0.image.size.width }) == [580, 580, 360],
                  controller.panel.isKeyWindow, controller.isShown, controller.state.selectedID == b.id else {
                throw UserFacingError("Smoke: stale image action, repeated ⌘T or hover Space changed target or focus")
            }
            let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
            content.addSubview(editor)
            controller.panel.makeFirstResponder(editor)
            guard controller.handle(event(49), mouseLocation: point) != nil,
                  controller.handle(event(17, .command), mouseLocation: point) != nil else {
                throw UserFacingError("Smoke: image command intercepted text input")
            }
            editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            guard controller.handle(event(49), mouseLocation: point) != nil,
                  controller.handle(event(17, .command), mouseLocation: point) != nil,
                  model.capture.pins.count == 3, NSPasteboard.general.changeCount == stamp else {
                throw UserFacingError("Smoke: image command interrupted IME or modified the pasteboard")
            }
            editor.unmarkText()
        }
        print("PASS: both clipboard layouts pin keyboard selection B via ⌘T and the accessibility callback, Space pins hovered A, input and clipboard untouched")
    }
}
