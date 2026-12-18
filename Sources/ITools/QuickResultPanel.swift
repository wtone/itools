import AppKit

/// A nonactivating shortcut to a file that has already been written.
final class QuickResultPanel: NSPanel {
    var onPrimary: ((CGRect) -> Void)?
    var onSecondary: ((CGRect) -> Void)?
    var onDismiss: (() -> Void)?
    private let preview = ResultPreview()
    private let duration: TimeInterval
    private var timeout: Timer?
    private var flight: NSPanel?
    private var tracking: NSTrackingArea?
    private var hovering = false
    private var dismissed = false
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func dismissAll() {
        for window in NSApp.windows {
            if let card = window as? QuickResultPanel { card.close() }
            if let progress = window as? ClipboardQueueProgress { progress.dismiss() }
            if let undo = window as? WindowLayoutUndoPanel { undo.dismiss() }
        }
    }

    init(image: NSImage, file: URL, title: String, primary: String, primarySymbol: String,
         secondary: String, secondarySymbol: String, duration: TimeInterval = 4) {
        self.duration = duration
        let size = CGSize(width: 248, height: 192)
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .clear; isOpaque = false; hasShadow = true
        animationBehavior = .none; hidesOnDeactivate = false; canHide = false
        level = .floating; sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let card = NSView(frame: CGRect(origin: .zero, size: size))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.white.cgColor
        card.layer?.cornerRadius = 15
        card.layer?.cornerCurve = .continuous
        card.layer?.masksToBounds = true
        appearance = NSAppearance(named: .aqua)
        contentView = card
        let actionColor = InterfaceStyle.actionBlue
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = actionColor
        label.frame = CGRect(x: 12, y: 159, width: 196, height: 20)
        card.addSubview(label)
        preview.frame = CGRect(x: 10, y: 49, width: 228, height: 106)
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor(white: 0.95, alpha: 1).cgColor
        preview.layer?.cornerRadius = 7; preview.layer?.masksToBounds = true
        preview.image = image; preview.imageScaling = .scaleProportionallyUpOrDown
        preview.file = file
        preview.toolTip = "拖动缩略图发送文件"
        card.addSubview(preview)
        func button(_ text: String, _ symbol: String, _ x: CGFloat, _ action: Selector) -> NSButton {
            let b = NSButton(title: text, image: NSImage(systemSymbolName: symbol, accessibilityDescription: text) ?? NSImage(), target: self, action: action)
            b.isBordered = false; b.font = .systemFont(ofSize: 13, weight: .medium)
            b.frame = CGRect(x: x, y: 9, width: 110, height: 32)
            b.wantsLayer = true; b.layer?.cornerRadius = 8
            card.addSubview(b)
            return b
        }
        let first = button(primary, primarySymbol, 128, #selector(performPrimary))
        first.layer?.backgroundColor = actionColor.cgColor; first.contentTintColor = .white
        let second = button(secondary, secondarySymbol, 10, #selector(performSecondary))
        second.layer?.backgroundColor = actionColor.withAlphaComponent(0.1).cgColor; second.contentTintColor = actionColor
        let dismiss = button("", "xmark", 211, #selector(dismissResult))
        dismiss.frame = CGRect(x: 212, y: 158, width: 28, height: 28)
        dismiss.setAccessibilityLabel("关闭"); dismiss.contentTintColor = .secondaryLabelColor
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        card.addTrackingArea(area); tracking = area
    }

    func present(from source: CGRect?, avoiding: [CGRect] = []) {
        let mouse = NSEvent.mouseLocation
        let center = source.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mouse
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { close(); return }
        let bounds = screen.visibleFrame.insetBy(dx: 18, dy: 18)
        let size = frame.size
        let corners = [bounds.minY, bounds.maxY - size.height].flatMap { y in
            [bounds.maxX - size.width, bounds.minX].map { x in CGRect(origin: CGPoint(x: x, y: y), size: size) }
        }
        let target = corners.first { rect in
            !rect.insetBy(dx: -12, dy: -12).contains(mouse) && !avoiding.contains(where: { $0.intersects(rect) })
        } ?? corners.first { !$0.contains(mouse) } ?? corners[0]
        setFrame(target, display: false)
        alphaValue = reduceMotion ? 1 : 0
        orderFrontRegardless()
        if !reduceMotion {
            if let source, source.width > 0, source.height > 0 {
                let ghost = NSPanel(contentRect: source, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                ghost.isReleasedWhenClosed = false; ghost.ignoresMouseEvents = true; ghost.animationBehavior = .none
                ghost.backgroundColor = .clear; ghost.isOpaque = false; ghost.sharingType = .none
                ghost.level = level; ghost.collectionBehavior = collectionBehavior; ghost.hidesOnDeactivate = false
                let image = NSImageView()
                image.image = preview.image; image.imageScaling = .scaleProportionallyUpOrDown
                ghost.contentView = image; flight = ghost; ghost.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                flight?.animator().setFrame(convertToScreen(preview.frame), display: true)
                flight?.animator().alphaValue = 0.35
                animator().alphaValue = 1
            } completionHandler: { [weak self] in self?.endFlight() }
        }
        scheduleDismissal()
    }

    private func endFlight() { flight?.close(); flight = nil }
    private func scheduleDismissal() {
        timeout?.invalidate()
        guard !hovering, !preview.dragging, !dismissed else { return }
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in self?.dismissResult() }
        timeout = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }
    fileprivate func setHover(_ inside: Bool) {
        hovering = inside
        scheduleDismissal()
        guard !reduceMotion else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            preview.animator().frame = inside ? CGRect(x: 6, y: 46, width: 236, height: 112) : CGRect(x: 10, y: 49, width: 228, height: 106)
        }
    }
    @objc private func dismissResult() {
        guard !reduceMotion else { close(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12; animator().alphaValue = 0
        } completionHandler: { [weak self] in self?.close() }
    }
    @objc func performPrimary() { performAction(onPrimary) }
    @objc func performSecondary() { performAction(onSecondary) }
    private func performAction(_ action: ((CGRect) -> Void)?) {
        guard !dismissed else { return }
        let source = convertToScreen(preview.frame)
        close()
        action?(source)
    }
    override func close() {
        guard !dismissed else { return }
        dismissed = true
        timeout?.invalidate(); timeout = nil
        endFlight()
        if let tracking { contentView?.removeTrackingArea(tracking) }
        super.close()
        onDismiss?()
        onDismiss = nil; onPrimary = nil; onSecondary = nil
    }
}

private final class ResultPreview: NSImageView, NSDraggingSource {
    var file: URL?
    private(set) var dragging = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        guard let file, let image, !dragging else { return }
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: image)
        dragging = true
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
        guard let panel = window as? QuickResultPanel else { return }
        if operation.isEmpty { panel.setHover(panel.frame.contains(screenPoint)) } else { panel.close() }
    }
}
