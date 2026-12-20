import AppKit
import SwiftUI

enum RecordingTargetStripSmokeChecks {
    static func run() throws {
        let choices = (1...9).map { index -> RecordingTarget in
            let source = RecordingWindowSource(id: CGWindowID(index), pid: ProcessInfo.processInfo.processIdentifier,
                                               app: "示例", name: "窗口 \(index)", frame: .zero)
            return RecordingTarget(displayID: 1, name: source.app, detail: source.name, window: source)
        }
        var selection = RecordingTargetSelection()
        selection.target = choices[7]
        var selected: RecordingTarget? { selection.target }
        let target = Binding(get: { selection }, set: { selection = $0 })
        let frame = NSRect(x: 0, y: 0, width: 680, height: 166)
        let panel = NSPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let view = NSHostingView(rootView: RecordingTargetStrip(choices: choices, selection: target, revision: 0)
            .frame(width: frame.width, height: frame.height))
        panel.contentView = view; view.frame = frame
        func layout() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            view.layoutSubtreeIfNeeded()
        }
        func findScroll(_ node: NSView) -> NSScrollView? {
            if let scroll = node as? NSScrollView { return scroll }
            for child in node.subviews { if let found = findScroll(child) { return found } }
            return nil
        }
        layout()
        guard let scroll = findScroll(view), let document = scroll.documentView,
              document.bounds.width > 2 * frame.width, document.bounds.height <= frame.height,
              scroll.contentView.bounds.minX > frame.width else {
            throw UserFacingError("Smoke: window strip is paginated or the selected window is out of view")
        }
        func wheel(_ y: Int32, _ x: Int32 = 0) -> Bool {
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
            return HorizontalScrollWheel.scroll(NSEvent(cgEvent: cg)!, in: scroll)
        }
        guard wheel(3000), scroll.contentView.bounds.minX == 0, selected?.id == choices[7].id else {
            throw UserFacingError("Smoke: scrolling the window strip moved the recording selection")
        }
        layout()
        let point = NSPoint(x: 110, y: 75)
        let hit = view.hitTest(point)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { hit?.mouseDown(with: event) } else { hit?.mouseUp(with: event) }
        }
        layout()
        guard selected?.id == choices.first?.id, wheel(-3000), scroll.contentView.bounds.minX > frame.width,
              !wheel(0, -20), selected?.id == choices.first?.id else {
            throw UserFacingError("Smoke: window click, reverse scroll or native horizontal gesture failed")
        }
        print("PASS: nine window cards in one row, selection restore, wheel both ways, click after scrolling and native horizontal gestures")
        guard !selection.allowsHover else { throw UserFacingError("Smoke: clicking a window did not lock the mode") }
        let window = choices[1]
        selection.choose(window)
        for mode in RecordingMode.allCases where mode != .window {
            if selection.allowsHover { selection.modeChanged(to: mode) }
            guard selected?.id == window.id else { throw UserFacingError("Smoke: hover discarded the selected window") }
        }
        selection.target = nil
        guard !selection.allowsHover else { throw UserFacingError("Smoke: window refresh unlocked mode switching") }
        selection.restore(window.id, from: choices)
        guard selected?.id == window.id else { throw UserFacingError("Smoke: refresh dropped a live target") }
        selection.restore(window.id, from: choices.filter { $0.id != window.id })
        guard selected == nil else { throw UserFacingError("Smoke: a closed window was replaced or remained selected") }
        selection.choose(window)
        selection.modeChanged(to: .display)
        guard selected == nil, selection.allowsHover else { throw UserFacingError("Smoke: explicit mode switch failed") }
        let display = RecordingTarget(displayID: 1, name: "主屏幕", detail: "", window: nil)
        selection.target = display
        guard selection.allowsHover else { throw UserFacingError("Smoke: automatic display blocked hover") }
        selection.choose(display)
        guard !selection.allowsHover else { throw UserFacingError("Smoke: hover could replace a chosen display") }
        selection.modeChanged(to: .window)
        selection.query = "课件"
        guard selected == nil, !selection.allowsHover else { throw UserFacingError("Smoke: hover could lose a window search") }
        print("PASS: chosen window survives all three hover routes and refresh, closed target invalidates, explicit mode change and chosen/default screens differ")
    }
}
