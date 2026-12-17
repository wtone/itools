import AppKit
import IToolsCore

enum WindowLayoutSmokeChecks {
    static func run() throws {
        guard let primary = NSScreen.screens.first else { throw UserFacingError("Smoke: no display for layout preview") }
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
    }

    private static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1
            && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }
}
