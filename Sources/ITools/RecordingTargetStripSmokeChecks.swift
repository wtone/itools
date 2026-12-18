import AppKit
import SwiftUI

enum RecordingTargetStripSmokeChecks {
    static func run() throws {
        let choices = (1...9).map { index -> RecordingTarget in
            let source = RecordingWindowSource(id: CGWindowID(index), pid: ProcessInfo.processInfo.processIdentifier,
                                               app: "示例", name: "窗口 \(index)", frame: .zero)
            return RecordingTarget(displayID: 1, name: source.app, detail: source.name, window: source)
        }
        var selected: RecordingTarget? = choices[7]
        let target = Binding(get: { selected }, set: { selected = $0 })
        let frame = NSRect(x: 0, y: 0, width: 680, height: 166)
        let panel = NSPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let view = NSHostingView(rootView: RecordingTargetStrip(choices: choices, target: target, revision: 0)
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
    }
}
