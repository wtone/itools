import AppKit

final class ScrollFixtureDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let scroll = NSScrollView()
    private let card = NSBox()
    private var secondary: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.screens.first else { NSApp.terminate(nil); return }
        let visible = screen.visibleFrame
        let width = min(1000, visible.width - 100), height = min(700, visible.height - 100)
        let frame = NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "iTools 长截图合成测试页面"; window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let button = NSButton(title: "iTools 区域截图测试", target: nil, action: nil)
        button.frame = NSRect(x: width / 2 - 110, y: 14, width: 220, height: 32)
        content.addSubview(button)
        scroll.frame = NSRect(x: 24, y: 64, width: width - 48, height: height - 88)
        scroll.autoresizingMask = [.width, .height]; scroll.hasVerticalScroller = true
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: scroll.frame.width - 20, height: 8000))
        text.isEditable = false; text.font = NSFont.systemFont(ofSize: 24)
        text.string = (1...100).map { "Section \($0): iTools scrolling fixture, reference \($0 * 137).\n\nSynthetic scrolling content.\n\n" }.joined()
        text.isVerticallyResizable = true
        text.textContainer?.containerSize = NSSize(width: scroll.frame.width - 20, height: .greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text; content.addSubview(scroll); window.contentView = content
        // Only tagged test events read the fixture's named pasteboard. Never read the user's clipboard.
        let inputs = (0..<3).map { _ in NSTextView(frame: CGRect(x: 0, y: 0, width: 260, height: 30)) }
        var next = 0
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 9, event.modifierFlags.contains(.command),
                  event.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x49545053 else { return event }
            let board = NSPasteboard(name: .init("app.itools.fixture.\(ProcessInfo.processInfo.processIdentifier)"))
            guard next < inputs.count, inputs[next].readSelection(from: board, type: .string) else {
                NSLog("FAIL: tagged paste arrived without a readable string")
                return nil
            }
            next += 1
            board.clearContents()
            let acknowledged = board.setString(inputs.prefix(next).map(\.string).joined(separator: "\n"), forType: .init("app.itools.fixture.receipt"))
            NSLog("Fixture input \(next), receipt written \(acknowledged)")
            return nil
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(scrollOnce(_:)), name: .init("app.itools.scrollfixturedebug.scroll"),
            object: String(ProcessInfo.processInfo.processIdentifier), suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(toggleSecondary(_:)), name: .init("app.itools.scrollfixturedebug.layout"),
            object: String(ProcessInfo.processInfo.processIdentifier), suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(focusText(_:)), name: .init("app.itools.scrollfixturedebug.focusText"),
            object: String(ProcessInfo.processInfo.processIdentifier), suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(showCard(_:)), name: .init("app.itools.scrollfixturedebug.card"),
            object: String(ProcessInfo.processInfo.processIdentifier), suspensionBehavior: .deliverImmediately)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
    }
    @objc private func showCard(_ notification: Notification) {
        guard let content = window.contentView, let color = notification.userInfo?["color"] as? String else { return }
        if card.superview == nil {
            card.boxType = .custom; card.titlePosition = .noTitle; card.borderWidth = 0
            card.frame = CGRect(x: content.bounds.midX - 80, y: content.bounds.midY - 60, width: 160, height: 120)
            content.addSubview(card)
        }
        switch color {
        case "blue": card.fillColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        case "red": card.fillColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        case "green": card.fillColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        default: card.removeFromSuperview()
        }
        card.needsDisplay = true
        window.displayIfNeeded()
    }
    @objc private func focusText(_ notification: Notification) {
        guard let text = scroll.documentView as? NSTextView, let editable = notification.userInfo?["editable"] as? Bool else { return }
        text.isEditable = editable
        text.isSelectable = true
        window.makeFirstResponder(text)
    }
    @objc private func toggleSecondary(_ notification: Notification) {
        if let secondary {
            secondary.close()
            self.secondary = nil
            window.makeKeyAndOrderFront(nil)
        } else {
            let other = NSWindow(contentRect: NSRect(x: 120, y: 110, width: 380, height: 280),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            other.isReleasedWhenClosed = false
            other.title = "iTools 布局还原合成窗口"
            secondary = other
            other.makeKeyAndOrderFront(nil)
        }
    }
    @objc private func scrollOnce(_ notification: Notification) {
        let clip = scroll.contentView
        clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + 120))
        scroll.reflectScrolledClipView(clip)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
let delegate = ScrollFixtureDelegate()
app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
