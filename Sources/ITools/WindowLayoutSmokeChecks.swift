import AppKit
import IToolsCore

enum WindowLayoutSmokeChecks {
    static func run() throws {
        guard let primary = NSScreen.screens.first else { throw UserFacingError("Smoke: no display for layout preview") }
        try checkRestoreFailures()
        try checkDetachedDisplay()
        try checkLayoutFeedback(in: primary.visibleFrame)
        try checkSnapshotTarget()
        let overlay = WindowLayoutOverlay()
        let hud = WindowLayoutUndoPanel()
        defer { overlay.orderOut(nil); hud.dismiss() }
        let key = NSApp.keyWindow
        for screen in NSScreen.screens {
            let frame = screen.visibleFrame
            let target = CGRect(x: frame.midX - 75, y: primary.frame.maxY - frame.midY - 50, width: 150, height: 100)
            guard let display = WindowLayoutDisplay(containing: target), display.visible == frame else {
                throw UserFacingError("Smoke: window preview chose the wrong display")
            }
            for layout in WindowLayout.allCases {
                overlay.show(layout, on: display)
                let preview = overlay.destination.offsetBy(dx: frame.minX, dy: frame.minY)
                let actual = CGRect(x: preview.minX, y: primary.frame.maxY - preview.maxY, width: preview.width, height: preview.height)
                guard overlay.isVisible, overlay.ignoresMouseEvents, !overlay.canBecomeKey,
                      NSApp.keyWindow === key, close(actual, display.frame(for: layout)), frame.contains(preview) else {
                    throw UserFacingError("Smoke: layout preview displaced focus or disagreed with \(layout.rawValue)")
                }
            }
            overlay.orderOut(nil)
        }
        var undoCount = 0
        hud.show("测试布局", in: primary.visibleFrame) { undoCount += 1; hud.dismiss() }
        hud.button.performClick(nil)
        guard undoCount == 1, !hud.isVisible, NSApp.keyWindow === key else {
            throw UserFacingError("Smoke: layout undo did not fire once without focus")
        }
        print("PASS: all \(WindowLayout.allCases.count) layout previews on \(NSScreen.screens.count) displays agree with AX frames, preserve focus and offer undo")
        guard ProcessInfo.processInfo.arguments.contains("--scroll-fixture-check") else { return }
        guard AXIsProcessTrusted() else {
            print("SKIP: live layout changes require Accessibility permission")
            return
        }
        try runFixture()
    }

    private static func checkSnapshotTarget() throws {
        let frame = CGRect(x: -300, y: 42, width: 270, height: 320)
        let target: [String: Any] = [kCGWindowNumber as String: CGWindowID(10), kCGWindowOwnerPID as String: pid_t(42),
            kCGWindowLayer as String: 0, kCGWindowName as String: "Target", kCGWindowAlpha as String: 1.0,
            kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowSharingState as String: CGWindowSharingType.readOnly.rawValue]
        var sibling = target
        sibling[kCGWindowNumber as String] = CGWindowID(11)
        sibling[kCGWindowName as String] = "Other"
        var protected = target
        protected[kCGWindowSharingState as String] = CGWindowSharingType.none.rawValue
        guard WindowLayoutSnapshot.windowID(pid: 42, frame: frame, title: "Target", windows: [sibling, target]) == 10,
              WindowLayoutSnapshot.windowID(pid: 42, frame: frame, title: nil, windows: [sibling, target]) == nil,
              WindowLayoutSnapshot.windowID(pid: 42, frame: frame, title: "Target", windows: [protected, sibling]) == nil,
              WindowLayoutSnapshot.windowID(pid: 43, frame: frame, title: "Target", windows: [target]) == nil else {
            throw UserFacingError("Smoke: layout thumbnail could select an unrelated, protected or ambiguous window")
        }
        print("PASS: window snapshots reject ambiguous, protected and other-process matches")
    }

    private static func checkRestoreFailures() throws {
        let rect = CGRect(x: 250, y: 25, width: 432, height: 333)
        let moved = rect.offsetBy(dx: 80, dy: 0)
        let fixed = CGRect(x: 250, y: 25, width: 420, height: 333)
        guard WindowService.placement(nil, expected: rect) == .unconfirmed,
              WindowService.placement(moved, expected: rect) == .limited,
              WindowService.placement(fixed, expected: rect) == .limited else {
            throw UserFacingError("Smoke: missing, position-only or fixed-size layout reported as successful")
        }
        let element = AXUIElementCreateSystemWide() // Only compared in memory; test never calls AX for it.
        let first = WindowService.LayoutChange(target: element, original: rect)
        let second = WindowService.LayoutChange(target: element, original: moved)
        var history = [first, second]
        for error in [AXError.apiDisabled, .cannotComplete, .attributeUnsupported, .noValue] {
            let result = Result { try WindowService.restoreLast(&history) { _, _ in
                try WindowService.check(error, fallback: "模拟拒绝")
                return .matched
            } }
            guard case .failure = result, history.count == 2 else {
                throw UserFacingError("Smoke: a temporary AX error consumed a restore step")
            }
        }
        for status in [WindowService.Placement.unconfirmed, .limited] {
            let result = try WindowService.restoreLast(&history) { _, _ in status }
            guard result == status, history.count == 2 else { throw UserFacingError("Smoke: unverified layout lost retry") }
        }
        var scoped = history
        var attempted = [CGRect]()
        let stale = try WindowService.restoreLast(&scoped, operation: first.id) { _, frame in
            attempted.append(frame); return .matched
        }
        guard stale == nil, attempted.isEmpty, scoped.count == 2 else {
            throw UserFacingError("Smoke: stale undo touched a newer layout of the same window")
        }
        let closed = try WindowService.restoreLast(&scoped, operation: second.id) { _, frame in
            attempted.append(frame)
            if frame == moved { try WindowService.check(.invalidUIElement, fallback: "已关闭") }
            return .matched
        }
        guard closed == nil, attempted == [moved], scoped.map(\.id) == [first.id] else {
            throw UserFacingError("Smoke: closed-window undo consumed an earlier layout")
        }
        let next = try WindowService.restoreLast(&scoped) { _, frame in attempted.append(frame); return .matched }
        guard next == .matched, attempted == [moved, rect], scoped.isEmpty else {
            throw UserFacingError("Smoke: global restore did not retain the earlier layout after failed undo")
        }
        print("PASS: stale and closed-window undo never move an earlier window, global restore retains it")
        let restored = try WindowService.restoreLast(&history) { _, frame in
            if frame == moved { try WindowService.check(.invalidUIElement, fallback: "已关闭") }
            return WindowService.placement(frame, expected: rect)
        }
        guard restored == .matched, history.isEmpty else { throw UserFacingError("Smoke: closed window blocked undo") }
        print("PASS: layout compares position and size, skips only invalid windows, keeps uncertain/limited and AX failures retryable")
    }

    private static func checkDetachedDisplay() throws {
        let primary = WindowLayoutDisplay.accessibilityFrame(CGRect(x: 0, y: 50, width: 1200, height: 825), primaryTop: 900)
        let left = WindowLayoutDisplay.accessibilityFrame(CGRect(x: -1600, y: 160, width: 1600, height: 960), primaryTop: 900)
        let original = CGRect(x: -1120, y: -190, width: 800, height: 520)
        let element = AXUIElementCreateSystemWide()
        let earlier = WindowService.LayoutChange(target: element, original: CGRect(x: 90, y: 60, width: 640, height: 400))
        let latest = WindowService.LayoutChange(target: element, original: original)
        var history = [earlier, latest], writes = [CGRect]()
        var screens = [primary]
        func restore(_ operation: UUID? = nil, move: Bool = false, status: WindowService.Placement = .matched) throws -> WindowService.Placement? {
            try WindowService.restoreLast(&history, operation: operation) { _, saved in
                let destination = try WindowService.restoreFrame(saved, visible: screens, moveTo: move ? primary : nil)
                writes.append(destination)
                return status
            }
        }
        do {
            _ = try restore()
            throw UserFacingError("Smoke: disconnected screen silently moved the window")
        } catch is WindowService.OffscreenRestore {}
        guard writes.isEmpty, history.map(\.id) == [earlier.id, latest.id] else {
            throw UserFacingError("Smoke: waiting for the display changed the window or history")
        }
        screens.append(left)
        guard try restore() == .matched, writes == [original], history.map(\.id) == [earlier.id] else {
            throw UserFacingError("Smoke: reconnect did not restore the negative original position")
        }
        screens = [primary]
        history.append(latest)
        let centered = CGRect(x: 200, y: 177.5, width: 800, height: 520)
        guard try restore(latest.id, move: true, status: .limited) == .limited, history.last?.id == latest.id,
              try restore(latest.id, move: true) == .matched, writes.last == centered,
              try restore(latest.id, move: true) == nil, history.last?.id == earlier.id,
              try restore() == .matched, writes.last == earlier.original, history.isEmpty else {
            throw UserFacingError("Smoke: fallback lost a retry, consumed another undo or blocked the previous layout")
        }
        let partial = CGRect(x: -799, y: 30, width: 800, height: 500)
        let large = CGRect(x: -1600, y: -200, width: 1500, height: 950)
        guard try WindowService.restoreFrame(partial, visible: screens, moveTo: nil) == partial,
              try WindowService.restoreFrame(large, visible: screens, moveTo: primary) == primary else {
            throw UserFacingError("Smoke: partial overlap prompted or a large window exceeded the current visible frame")
        }
        print("PASS: synthetic left-screen disconnect, defer, reconnect, explicit fit, retry, stale undo and earlier global restore")
    }

    private static func checkLayoutFeedback(in visible: CGRect) throws {
        let service = WindowService(application: { nil })
        let hud = service.undo, key = NSApp.keyWindow
        defer { hud.dismiss() }
        var moves = 0, prompts = 0
        hud.show("原位置已不在可见区域", in: visible, offerMove: true) { moves += 1 }
        hud.retryLater.performClick(nil)
        guard !hud.isVisible, moves == 0 else { throw UserFacingError("Smoke: waiting for reconnect moved the window") }
        hud.show("原位置已不在可见区域", in: visible, offerMove: true) { moves += 1 }
        hud.button.performClick(nil)
        guard moves == 1 else { throw UserFacingError("Smoke: move to current display did not fire once") }
        for status in [AXError.cannotComplete, .noValue, .apiDisabled] {
            hud.dismiss()
            do { try WindowService.check(status, fallback: "模拟没有窗口") }
            catch { service.layoutFailed(error) { prompts += 1 } }
            guard hud.isVisible == (status != .apiDisabled), NSApp.keyWindow === key else {
                throw UserFacingError("Smoke: window shortcut failure did not use the expected feedback")
            }
        }
        service.layoutFailed(WindowService.fullScreenError) { prompts += 1 }
        guard prompts == 1, hud.isVisible, hud.button.isHidden, hud.retryLater.isHidden,
              hud.contentView?.subviews.compactMap({ $0 as? NSTextField }).first?.stringValue.contains("退出全屏") == true,
              !hud.canBecomeKey, !hud.canBecomeMain, hud.styleMask.contains(.nonactivatingPanel), NSApp.keyWindow === key else {
            throw UserFacingError("Smoke: layout failure took focus, retained a stale action or failed to request permission")
        }
        print("PASS: simulated full-screen, missing and busy windows keep key focus; disabled AX alone routes to access guidance")
    }

    private static func runFixture() throws {
        let fixtures = NSRunningApplication.runningApplications(withBundleIdentifier: "app.itools.scrollfixturedebug")
        guard ProcessInfo.processInfo.arguments.contains("--smoke-test"), fixtures.count == 1,
              let fixture = fixtures.first else { throw UserFacingError("Smoke: dedicated layout fixture unavailable") }
        // This service can only resolve the dedicated synthetic window, even if focus changes mid-check.
        let windows = WindowService(application: { fixture })
        let target = try WindowService.current(pid: fixture.processIdentifier)
        let original = try WindowService.frame(target)
        guard let display = WindowLayoutDisplay(containing: original) else {
            throw UserFacingError("Smoke: layout fixture has no display")
        }
        defer { windows.cancelPreview(); windows.undo.dismiss() }
        windows.preview(.left)
        windows.cancelPreview()
        RunLoop.main.run(until: Date().addingTimeInterval(0.16))
        guard windows.landing.overlay == nil else { throw UserFacingError("Smoke: delayed layout preview survived cancel") }
        windows.preview(.left)
        let deadline = Date().addingTimeInterval(2)
        while windows.landing.overlay == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        guard let overlay = windows.landing.overlay, overlay.isVisible,
              close(overlay.destination, display.localFrame(for: .left)) else {
            throw UserFacingError("Smoke: left preview did not appear on fixture display")
        }
        windows.landing.leave(.left)
        windows.preview(.right)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard windows.landing.overlay === overlay, close(overlay.destination, display.localFrame(for: .right)),
              close(try WindowService.frame(target), original) else {
            throw UserFacingError("Smoke: changing layout previews moved the fixture or replaced the overlay")
        }
        windows.apply(.right)
        guard !overlay.isVisible, windows.undo.isVisible, close(try WindowService.frame(target), display.frame(for: .right)) else {
            throw UserFacingError("Smoke: fixture did not land at the previewed location")
        }
        windows.undo.button.performClick(nil)
        guard !windows.undo.isVisible, close(try WindowService.frame(target), original) else {
            throw UserFacingError("Smoke: layout undo did not restore fixture")
        }
        print("PASS: synthetic AX fixture, cancel, continuous left/right preview without movement, apply and undo")
        try checkPicker(windows, target: target, original: original, display: display)
        func toggleSecondary(open: Bool) throws -> AXUIElement {
            DistributedNotificationCenter.default().postNotificationName(
                .init("app.itools.scrollfixturedebug.layout"), object: String(fixture.processIdentifier),
                userInfo: nil, deliverImmediately: true)
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.06))
                if let focused = try? WindowService.current(pid: fixture.processIdentifier), CFEqual(focused, target) != open {
                    return focused
                }
            }
            throw UserFacingError("Smoke: layout fixture second window did not switch")
        }
        windows.apply(.right)
        let pending = try showPicker(windows)
        let secondary = try toggleSecondary(open: true)
        let secondaryFrame = try WindowService.frame(secondary)
        if pending.isVisible { try point(at: .left, in: pending, click: true) }
        guard !pending.isVisible, close(try WindowService.frame(secondary), secondaryFrame),
              close(try WindowService.frame(target), display.frame(for: .right)) else {
            throw UserFacingError("Smoke: confirming a stale picker moved a fixture after focus switched")
        }
        print("PASS: switching between windows of the same app invalidates the pending layout")
        windows.apply(.left)
        guard close(try WindowService.frame(secondary), display.frame(for: .left)),
              close(try WindowService.frame(target), display.frame(for: .right)) else {
            throw UserFacingError("Smoke: second layout changed the wrong fixture window")
        }
        windows.undo.button.performClick(nil)
        guard close(try WindowService.frame(secondary), secondaryFrame),
              close(try WindowService.frame(target), display.frame(for: .right)) else {
            throw UserFacingError("Smoke: live undo failed to restore only the second window")
        }
        windows.apply(.left)
        _ = try toggleSecondary(open: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        guard windows.undo.isVisible, !windows.undo.button.isHidden else {
            throw UserFacingError("Smoke: missing undo for closed fixture window")
        }
        windows.undo.button.performClick(nil)
        guard windows.undo.isVisible, windows.undo.button.isHidden,
              close(try WindowService.frame(target), display.frame(for: .right)) else {
            throw UserFacingError("Smoke: undo after closing B moved A or omitted the expiry notice")
        }
        windows.restore()
        guard close(try WindowService.frame(target), original), !windows.undo.isVisible else {
            throw UserFacingError("Smoke: closing the second AX fixture blocked restoring the first")
        }
        print("PASS: real two-window AX fixture undoes B only, closed B leaves A until global restore")
    }

    private static func showPicker(_ windows: WindowService, open: (() -> Void)? = nil) throws -> WindowLayoutPicker {
        if let open { open() } else { windows.showLayoutPicker() }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            while let event = NSApp.nextEvent(matching: .appKitDefined, until: .distantPast, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if let picker = windows.picker, picker.isVisible, picker.hasSnapshot, picker.buttonFrame(for: .left) != nil {
                return picker
            }
        }
        throw UserFacingError("Smoke: layout picker, window thumbnail or layout controls unavailable")
    }

    private static func point(at layout: WindowLayout, in picker: WindowLayoutPicker, click: Bool = false) throws {
        guard let frame = picker.buttonFrame(for: layout), let view = picker.contentView,
              view.convert(view.bounds, to: nil).contains(frame), !frame.isEmpty else {
            throw UserFacingError("Smoke: missing layout control \(layout.rawValue)")
        }
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: frame.midX, y: frame.midY), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: picker.windowNumber,
                               context: nil, eventNumber: 1, clickCount: type == .mouseMoved ? 0 : 1, pressure: 1)!
        }
        picker.sendEvent(mouse(.mouseMoved))
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        guard picker.previewedLayout == layout else { throw UserFacingError("Smoke: hover did not preview \(layout.rawValue)") }
        if click {
            picker.sendEvent(mouse(.leftMouseDown))
            picker.sendEvent(mouse(.leftMouseUp))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
    }

    private static func checkPicker(_ windows: WindowService, target: AXUIElement, original: CGRect,
                                    display: WindowLayoutDisplay) throws {
        let main = NSApp.windows.first { $0.identifier == AppDelegate.mainWindowID }
        let model = AppModel(windows: windows)
        let quickPanel = QuickPanelController(model: model)
        model.performQuickAction = { [weak quickPanel] in quickPanel?.perform($0) }
        var openedMain = false
        model.showWindow = { openedMain = true }
        let picker = try showPicker(windows) { model.performCommand("quick.splitScreen") }
        guard !openedMain, main?.isVisible != true, model.page == .overview,
              close(try WindowService.frame(target), original) else {
            throw UserFacingError("Smoke: picker opened the main window or resized the fixture on entry")
        }
        for layout in WindowLayout.allCases {
            try point(at: layout, in: picker)
            guard close(try WindowService.frame(target), original) else { throw UserFacingError("Smoke: hover moved the fixture") }
        }
        try point(at: .right, in: picker)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        guard picker.previewedLayout == .right else { throw UserFacingError("Smoke: late hover replaced the final layout") }
        if let path = ProcessInfo.processInfo.environment["ITOOLS_SMOKE_OUTPUT"], let view = picker.contentView {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw UserFacingError("Smoke: picker preview allocation failed") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path).appendingPathComponent("window-layout-picker.png"))
        }
        key(53, "\u{1b}", in: picker)
        guard !picker.isVisible, !windows.undo.isVisible, close(try WindowService.frame(target), original) else {
            throw UserFacingError("Smoke: Esc did not discard the layout preview")
        }
        func checkApplied(_ panel: WindowLayoutPicker, _ layout: WindowLayout) throws {
            guard !panel.isVisible, !openedMain, main?.isVisible != true, windows.undo.isVisible,
                  close(try WindowService.frame(target), display.frame(for: layout)) else {
                throw UserFacingError("Smoke: picker did not apply \(layout.rawValue) to the fixture")
            }
            windows.undo.button.performClick(nil)
            guard !windows.undo.isVisible, close(try WindowService.frame(target), original) else {
                throw UserFacingError("Smoke: picker undo did not restore the original window")
            }
        }
        let next = try showPicker(windows) { model.performCommand("utility.layout") }
        try point(at: .left, in: next, click: true)
        try checkApplied(next, .left)
        print("PASS: quick split and layout command open a standalone picker; all layouts preview without moving, Esc cancels, click applies and undo restores")

        let arrows = try showPicker(windows)
        try point(at: .left, in: arrows)
        key(124, "\u{f703}", in: arrows, flags: [.function, .numericPad])
        guard arrows.previewedLayout == .right, arrows.isVisible, !windows.undo.isVisible,
              close(try WindowService.frame(target), original) else {
            throw UserFacingError("Smoke: Right should only preview the half beside the hovered half")
        }
        key(36, "\r", in: arrows)
        try checkApplied(arrows, .right)
        let digit = try showPicker(windows)
        key(83, "1", in: digit, flags: .numericPad)
        try checkApplied(digit, .left)
        print("PASS: hover → Right previews only, Return and keypad 1 apply to the fixture, each restores independently")

        let fallback = WindowLayoutPicker(app: .current, display: display, original: original, snapshot: nil)
        defer { fallback.close() }
        fallback.present()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try checkPickerKeys(fallback)
        var cancelled = false
        fallback.onFinish = { layout in cancelled = layout == nil }
        try point(at: .center, in: fallback)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            fallback.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: 12, y: 12), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fallback.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        guard cancelled, !fallback.hasSnapshot, close(try WindowService.frame(target), original) else {
            throw UserFacingError("Smoke: no-thumbnail preview failed to cancel on outside click")
        }
        print("PASS: without a window image, preview still works and an outside click cancels")
    }

    private static func key(_ code: UInt16, _ text: String, in picker: WindowLayoutPicker,
                            flags: NSEvent.ModifierFlags = [], held: Bool = false) {
        picker.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: picker.windowNumber, context: nil,
            characters: flags.contains(.shift) && text == "0" ? ")" : text,
            charactersIgnoringModifiers: text, isARepeat: held, keyCode: code)!)
    }

    private static func checkPickerKeys(_ picker: WindowLayoutPicker) throws {
        var choices: [WindowLayout?] = []
        picker.onFinish = { choices.append($0) }
        key(125, "\u{f701}", in: picker)
        guard picker.previewedLayout != nil else { throw UserFacingError("Smoke: arrow failed to start layout preview") }
        try point(at: .right, in: picker)
        let path: [(UInt16, String, WindowLayout)] = [(123, "\u{f702}", .left), (124, "\u{f703}", .right),
            (124, "\u{f703}", .topLeft), (125, "\u{f701}", .bottomLeft), (126, "\u{f700}", .topLeft)]
        for (code, text, expected) in path {
            key(code, text, in: picker, flags: [.function, .numericPad])
            guard picker.previewedLayout == expected else { throw UserFacingError("Smoke: wrong arrow destination \(expected.rawValue)") }
        }
        try point(at: .middleThird, in: picker)
        for flag: NSEvent.ModifierFlags in [.command, .control, .option, .shift] { key(18, "1", in: picker, flags: flag) }
        key(18, "1", in: picker, held: true)
        guard choices.isEmpty, picker.previewedLayout == .middleThird else { throw UserFacingError("Smoke: unexpected modified/repeated digit action") }
        key(76, "\u{3}", in: picker, flags: .numericPad)
        guard choices == [.middleThird] else { throw UserFacingError("Smoke: keypad Enter ignored the latest hover") }
        let digits: [(String, UInt16, UInt16, WindowLayout)] = [
            ("1", 18, 83, .left), ("2", 19, 84, .right), ("3", 20, 85, .topLeft), ("4", 21, 86, .topRight),
            ("5", 23, 87, .bottomLeft), ("6", 22, 88, .bottomRight), ("7", 26, 89, .firstThird),
            ("8", 28, 91, .middleThird), ("9", 25, 92, .lastThird), ("0", 29, 82, .maximize), ("0", 29, 82, .center)
        ]
        for (digit, row, pad, layout) in digits {
            for code in [row, pad] {
                choices.removeAll()
                var flags: NSEvent.ModifierFlags = code == pad ? .numericPad : []
                if layout == .center { flags.insert(.shift) }
                key(code, digit, in: picker, flags: flags)
                guard choices == [layout] else { throw UserFacingError("Smoke: wrong layout for digit code \(code), flags \(flags)") }
            }
        }
        print("PASS: spatial arrows, pointer handoff, keypad Enter, all number row and keypad layouts, repeated/modified digit guards")
    }

    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1
            && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }
}
