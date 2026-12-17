import AppKit

struct PinEdgeSlot: Equatable {
    let display: CGDirectDisplayID
    let left: Bool
    let frame: CGRect
    let number: Int

    // Leave internal display seams available for moving a pin to the next monitor.
    static func side(startX: CGFloat, point: CGPoint, visible: CGRect, screen: CGRect, others: [CGRect]) -> Bool? {
        let left = point.x < visible.midX
        let distance = left ? startX - point.x : point.x - startX
        let beyond = CGPoint(x: left ? screen.minX - 1 : screen.maxX + 1, y: point.y)
        guard distance >= 16, abs(point.x - (left ? visible.minX : visible.maxX)) <= 18,
              point.y >= visible.minY, point.y < visible.maxY,
              !others.contains(where: { $0.contains(beyond) }) else { return nil }
        return left
    }

    static func nearest(display: CGDirectDisplayID, left: Bool, y: CGFloat, visible: CGRect,
                        occupied: [PinEdgeSlot]) -> PinEdgeSlot? {
        let x = left ? visible.minX + 3 : visible.maxX - 33
        let count = max(0, Int((visible.height - 8) / 60))
        let numbers = Set(occupied.filter { $0.display == display }.map(\.number))
        var number = 1
        while numbers.contains(number) { number += 1 }
        return (0..<count).compactMap { index -> PinEdgeSlot? in
            let top = visible.maxY - 8 - CGFloat(index) * 60
            let rect = CGRect(x: x, y: top - 52, width: 30, height: 52)
            guard !occupied.contains(where: { $0.frame.intersects(rect) }) else { return nil }
            return PinEdgeSlot(display: display, left: left, frame: rect, number: number)
        }.min { abs($0.frame.midY - y) < abs($1.frame.midY - y) }
    }
}

/// The pin remains the same top-level window so capture and group visibility also apply to its tab.
final class PinEdgeShelf: NSObject {
    private weak var pin: PinnedImagePanel?
    private var move: Timer?
    private var candidate: PinEdgeSlot?
    private var slot: PinEdgeSlot?
    private var hint: NSPanel?
    private var peek: NSPanel?
    private var retract: Timer?
    private var waitForExit = false

    func attach(to pin: PinnedImagePanel) {
        self.pin = pin
        NotificationCenter.default.addObserver(self, selector: #selector(willMove), name: NSWindow.willMoveNotification, object: pin)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func position(on screen: NSScreen, left: Bool, y: CGFloat) -> PinEdgeSlot? {
        guard let id = screen.captureGeometry?.id else { return nil }
        let occupied = NSApp.windows.compactMap { $0 as? PinnedImagePanel }
            .filter { $0 !== pin && $0.isShelved }.compactMap { $0.edge.slot }
        return .nearest(display: id, left: left, y: y, visible: screen.visibleFrame, occupied: occupied)
    }

    @objc private func screensChanged() {
        cancelInteraction()
        guard let pin, let slot, let display = NSScreen.screens.first(where: { $0.captureGeometry?.id == slot.display }) ?? NSScreen.main else { return }
        guard let next = position(on: display, left: slot.left, y: slot.frame.midY) else { restore(); return }
        self.slot = next
        pin.setFrame(next.frame, display: true)
        (pin.contentView as? NSButton)?.title = String(next.number)
    }

    @objc private func willMove() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { return }
        beginMove(at: NSEvent.mouseLocation)
    }

    // AppKit's native window drag may consume mouseUp. Poll only for the lifetime of that drag.
    func beginMove(at start: CGPoint) {
        guard move == nil, pin?.canShelve == true else { return }
        let timer = Timer(timeInterval: 1.0 / 40, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.track(startX: start.x, point: NSEvent.mouseLocation, pressed: NSEvent.pressedMouseButtons & 1 != 0)
        }
        move = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func track(startX: CGFloat, point: CGPoint, pressed: Bool) {
        guard let pin, pin.canShelve else { cancelInteraction(); return }
        let screens = NSScreen.screens
        var target: PinEdgeSlot?
        if let screen = screens.first(where: { $0.frame.contains(point) }),
           let left = PinEdgeSlot.side(startX: startX, point: point, visible: screen.visibleFrame, screen: screen.frame,
                                       others: screens.filter { $0 !== screen }.map(\.frame)) {
            target = position(on: screen, left: left, y: point.y)
        }
        if !pressed {
            cancelInteraction()
            if let target { collapse(pin, to: target) }
        } else if target != candidate {
            candidate = target
            hint?.close(); hint = nil
            guard let target else { return }
            let frame = target.frame
            let panel = overlay(CGRect(x: target.left ? frame.minX : frame.maxX - 106, y: frame.midY - 17, width: 106, height: 34))
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            let label = NSTextField(labelWithString: target.left ? "‹  松开收纳" : "松开收纳  ›")
            label.alignment = .center; label.textColor = .white
            label.font = .systemFont(ofSize: 13, weight: .semibold)
            label.frame = CGRect(x: 0, y: 9, width: 106, height: 17)
            panel.contentView?.addSubview(label)
            panel.orderFrontRegardless()
            hint = panel
        }
    }

    func cancelInteraction() {
        move?.invalidate(); move = nil
        hint?.close(); hint = nil; candidate = nil
        waitForExit = false
        endPeek()
    }

    private var tint: NSColor { NSColor(srgbRed: 0.01, green: 0.49, blue: 0.4, alpha: 1) }

    private func overlay(_ frame: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.animationBehavior = .none; panel.isReleasedWhenClosed = false
        panel.level = .floating; panel.hidesOnDeactivate = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = tint.cgColor
        panel.contentView?.layer?.cornerRadius = 10
        return panel
    }

    private func button(in bounds: CGRect) -> NSButton {
        let button = NSButton(frame: bounds)
        button.target = self; button.action = #selector(restore)
        button.isBordered = false
        button.setAccessibilityLabel("展开并固定贴图")
        button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                              owner: self, userInfo: nil))
        return button
    }

    private func collapse(_ pin: PinnedImagePanel, to slot: PinEdgeSlot) {
        self.slot = slot
        waitForExit = slot.frame.contains(NSEvent.mouseLocation)
        let tab = button(in: CGRect(origin: .zero, size: slot.frame.size))
        tab.wantsLayer = true; tab.layer?.backgroundColor = tint.cgColor; tab.layer?.cornerRadius = 10
        tab.title = String(slot.number)
        tab.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        tab.image = NSImage(systemSymbolName: slot.left ? "chevron.right" : "chevron.left", accessibilityDescription: nil)
        tab.imagePosition = .imageAbove; tab.contentTintColor = .white
        tab.toolTip = "悬停查看 · 点击展开并固定"
        pin.shelve(as: tab, at: slot.frame)
        reveal(tab)
    }

    private func reveal(_ view: NSView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let animation = CABasicAnimation(keyPath: "transform.scale")
        animation.fromValue = 0.88; animation.toValue = 1
        animation.duration = 0.16; animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        view.layer?.add(animation, forKey: "reveal")
    }

    @objc func mouseEntered(with event: NSEvent) {
        retract?.invalidate(); retract = nil
        guard !waitForExit, peek == nil, let slot, let pin, pin.isVisible, let visible = pin.screen?.visibleFrame else { return }
        let fit = min(1, min(visible.width * 0.6, 460) / pin.image.size.width, visible.height * 0.7 / pin.image.size.height)
        let width = max(120, ceil(pin.image.size.width * fit)) + 12
        let height = max(48, ceil(pin.image.size.height * fit)) + 12
        let frame = CGRect(x: slot.left ? slot.frame.maxX : slot.frame.minX - width,
                           y: min(visible.maxY - height, max(visible.minY, slot.frame.midY - height / 2)),
                           width: width, height: height)
        let panel = overlay(frame)
        panel.level = pin.level
        panel.contentView?.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let photo = button(in: CGRect(origin: .zero, size: frame.size))
        photo.image = pin.image; photo.imagePosition = .imageOnly
        photo.imageScaling = .scaleProportionallyDown
        panel.contentView?.addSubview(photo)
        pin.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()
        peek = panel
        if let root = panel.contentView { reveal(root) }
    }

    @objc func mouseExited(with event: NSEvent) {
        waitForExit = false
        retract?.invalidate()
        guard peek != nil else { return }
        // Permit moving between the tab and its adjacent preview without closing either.
        let timer = Timer(timeInterval: 0.09, repeats: false) { [weak self] _ in self?.endPeek() }
        retract = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func endPeek() {
        retract?.invalidate(); retract = nil
        guard let panel = peek else { return }
        peek = nil
        panel.parent?.removeChildWindow(panel)
        panel.close()
    }

    @objc private func restore() {
        guard let pin, let slot, let visible = (pin.screen ?? NSScreen.main)?.visibleFrame else { return }
        cancelInteraction()
        self.slot = nil
        pin.unshelve(in: visible.insetBy(dx: 6, dy: 6), left: slot.left)
    }
}
