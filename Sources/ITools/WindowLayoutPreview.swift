import AppKit
import Combine
import IToolsCore
import QuartzCore

struct WindowLayoutDisplay {
    let visible: CGRect
    private let top: CGFloat

    init?(containing window: CGRect) {
        let screens = NSScreen.screens
        guard let primaryTop = screens.first?.frame.maxY else { return nil }
        let cocoa = CGRect(x: window.minX, y: primaryTop - window.maxY, width: window.width, height: window.height)
        func area(_ screen: NSScreen) -> CGFloat {
            let overlap = screen.frame.intersection(cocoa)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        guard let screen = screens.max(by: { area($0) < area($1) }) else { return nil }
        visible = screen.visibleFrame
        top = primaryTop
    }

    // Preview, commit and restore use the same top-left Accessibility coordinates.
    static func accessibilityFrame(_ visible: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: visible.minX, y: primaryTop - visible.maxY, width: visible.width, height: visible.height)
    }

    func frame(for layout: WindowLayout) -> CGRect {
        layout.frame(in: Self.accessibilityFrame(visible, primaryTop: top))
    }

    func localFrame(for layout: WindowLayout) -> CGRect {
        let rect = frame(for: layout)
        return CGRect(x: rect.minX - visible.minX, y: top - rect.maxY - visible.minY, width: rect.width, height: rect.height)
    }
}

final class WindowLayoutPreview {
    private let application: () -> NSRunningApplication?
    private(set) var target: AXUIElement?
    private var display: WindowLayoutDisplay?
    private var highlighted: WindowLayout?
    private var delay: Timer?
    private var revision = 0
    private var keys: Any?
    private var subscriptions = Set<AnyCancellable>()
    private(set) var overlay: WindowLayoutOverlay?

    init(application: @escaping () -> NSRunningApplication?) {
        self.application = application
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                self?.cancel()
            }.store(in: &subscriptions)
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.cancel() }.store(in: &subscriptions)
    }

    func request(_ layout: WindowLayout?) {
        guard let layout else { cancel(); return }
        delay?.invalidate()
        highlighted = layout
        if let display {
            overlay?.show(layout, on: display)
            return
        }
        if keys == nil {
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }
                self?.cancel()
                return nil
            }
        }
        revision += 1
        let token = revision
        schedule(after: 0.1) { [weak self] in
            guard let self, AXIsProcessTrusted(), let app = self.application(), !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { self?.cancel(); return }
            let pid = app.processIdentifier
            // An unresponsive application must not block pointer tracking or a menu.
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let window = try? WindowService.current(pid: pid, timeout: 0.25)
                let frame = window.flatMap { try? WindowService.frame($0) }
                RunLoop.main.perform(inModes: [.common]) { [weak self] in
                    guard let self, self.revision == token else { return }
                    guard let window, let frame, let display = WindowLayoutDisplay(containing: frame),
                          self.application()?.processIdentifier == pid, let layout = self.highlighted else {
                        self.cancel()
                        return
                    }
                    self.target = window
                    self.display = display
                    if self.overlay == nil { self.overlay = WindowLayoutOverlay() }
                    self.overlay?.show(layout, on: display)
                }
            }
        }
    }

    func leave(_ layout: WindowLayout) {
        guard highlighted == layout else { return }
        guard display != nil else { cancel(); return }
        // Crossing the gap between grid cells should retain the animating layer.
        schedule(after: 0.08) { [weak self] in self?.cancel() }
    }

    private func schedule(after seconds: TimeInterval, perform: @escaping () -> Void) {
        delay?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in perform() }
        delay = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func cancel() {
        revision += 1
        highlighted = nil
        delay?.invalidate(); delay = nil
        target = nil; display = nil
        if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
        overlay?.orderOut(nil)
        overlay = nil
    }

    deinit { cancel() }
}

final class WindowLayoutOverlay: NSPanel {
    private let highlight = CALayer()
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    var destination: CGRect { highlight.frame }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false; animationBehavior = .none; level = .floating
        backgroundColor = .clear; isOpaque = false; hasShadow = false
        ignoresMouseEvents = true; hidesOnDeactivate = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let canvas = NSView()
        canvas.wantsLayer = true
        contentView = canvas
        let tint = InterfaceStyle.selectionBlue
        highlight.backgroundColor = tint.withAlphaComponent(0.17).cgColor
        highlight.borderWidth = 3; highlight.borderColor = tint.cgColor
        highlight.cornerRadius = 14; highlight.cornerCurve = .continuous
        canvas.layer?.addSublayer(highlight)
    }

    func show(_ layout: WindowLayout, on display: WindowLayoutDisplay) {
        let visible = isVisible && frame == display.visible
        if !visible { setFrame(display.visible, display: false) }
        let previous = highlight.presentation() ?? highlight
        let start = previous.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        highlight.frame = display.localFrame(for: layout)
        highlight.removeAllAnimations()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            func animate(_ key: String, from: Any) {
                let change = CABasicAnimation(keyPath: key)
                change.fromValue = from
                change.duration = visible ? 0.15 : 0.12
                change.timingFunction = CAMediaTimingFunction(name: .easeOut)
                highlight.add(change, forKey: key)
            }
            if visible {
                animate("position", from: CGPoint(x: start.midX, y: start.midY))
                animate("bounds", from: CGRect(origin: .zero, size: start.size))
            } else {
                animate("opacity", from: 0)
            }
        }
        CATransaction.commit()
        if !visible { orderFrontRegardless() }
    }
}

final class WindowLayoutUndoPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private let label = NSTextField(labelWithString: "")
    let button = NSButton(title: "撤回", target: nil, action: nil)
    let retryLater = NSButton(title: "接回后再试", target: nil, action: nil)
    private var action: (() -> Void)?
    private var timeout: Timer?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 270, height: 46),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false; isOpaque = false; backgroundColor = .clear
        animationBehavior = .none; level = .floating; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        let hud = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        hud.material = .hudWindow; hud.state = .active; hud.wantsLayer = true
        hud.layer?.cornerRadius = 14; hud.layer?.masksToBounds = true
        hud.appearance = NSAppearance(named: .vibrantDark)
        contentView = hud
        label.frame = NSRect(x: 15, y: 14, width: 183, height: 18)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        button.bezelStyle = .rounded
        button.target = self; button.action = #selector(restore)
        retryLater.bezelStyle = .rounded
        retryLater.target = self; retryLater.action = #selector(dismiss)
        hud.addSubview(label); hud.addSubview(button); hud.addSubview(retryLater)
    }

    func show(_ message: String, in visible: CGRect, offerMove: Bool = false, restore: (() -> Void)? = nil) {
        timeout?.invalidate()
        label.stringValue = message
        action = restore
        button.isHidden = restore == nil
        button.title = offerMove ? "移到当前屏幕" : "撤回"
        retryLater.isHidden = !offerMove
        let actionWidth: CGFloat = offerMove ? 430 : 270
        let width = restore == nil ? min(visible.width - 24, max(270, label.intrinsicContentSize.width + 30)) : actionWidth
        setContentSize(CGSize(width: width, height: 46))
        label.frame.size.width = restore == nil ? width - 30 : 183
        button.frame = NSRect(x: 194, y: 7, width: offerMove ? 120 : 70, height: 32)
        retryLater.frame = NSRect(x: 314, y: 7, width: 110, height: 32)
        setFrameOrigin(CGPoint(x: visible.midX - frame.width / 2, y: visible.minY + 26))
        alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || isVisible ? 1 : 0
        orderFrontRegardless()
        if alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                self.animator().alphaValue = 1
            }
        }
        timeout = Timer.scheduledTimer(withTimeInterval: offerMove ? 12 : 3.5, repeats: false) { [weak self] _ in self?.dismiss() }
    }

    @objc private func restore() { action?() }
    @objc func dismiss() {
        timeout?.invalidate(); timeout = nil
        action = nil
        orderOut(nil)
    }
}
