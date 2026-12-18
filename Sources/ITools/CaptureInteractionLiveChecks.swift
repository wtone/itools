import AppKit
import IToolsCore

enum CaptureInteractionLiveChecks {
    static func run(model: AppModel, display: CaptureDisplayGeometry,
                    fixture: ScrollingCaptureController.CaptureWindowTarget, primaryTop: CGFloat) throws {
        let frame = CGRect(x: fixture.bounds.minX - display.frame.minX,
                           y: primaryTop - fixture.bounds.maxY - display.frame.minY,
                           width: fixture.bounds.width, height: fixture.bounds.height)
        let service = model.capture
        guard ProcessInfo.processInfo.arguments.contains("--scroll-fixture-check"),
              NSRunningApplication(processIdentifier: fixture.pid)?.bundleIdentifier == "app.itools.scrollfixturedebug",
              CGRect(origin: .zero, size: display.frame.size).contains(frame), service.pins.isEmpty,
              let main = NSApp.windows.first(where: { $0.identifier == AppDelegate.mainWindowID }) else {
            throw UserFacingError("Smoke: isolated fixture or main window is unavailable")
        }
        let board = NSPasteboard.withUniqueName()
        let previousShow = service.onShow
        var requestedEditor = false
        service.onShow = { requestedEditor = true }
        defer {
            service.cancelRegionCapture(); service.cancelLongCapture()
            service.pins.forEach { $0.close() }; board.releaseGlobally(); service.onShow = previousShow
        }
        func requireFixture() throws {
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            for info in windows {
                guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ProcessInfo.processInfo.processIdentifier,
                      (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                      let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { continue }
                if pid == fixture.pid, rect == fixture.bounds { return }
                if info[kCGWindowLayer as String] as? Int32 == CGWindowLevelForKey(.cursorWindow) { continue }
                // The Dock owns a screen-sized layer even when the capture fixture is fully visible.
                if info[kCGWindowLayer as String] as? Int == 20, rect.contains(fixture.bounds),
                   NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock" { continue }
                if rect.intersects(fixture.bounds) {
                    throw UserFacingError("Smoke: fixture obstruction layer \(info[kCGWindowLayer as String] ?? "?") alpha \(info[kCGWindowAlpha as String] ?? "?") size \(rect.size) own=\(pid == fixture.pid)")
                }
            }
            throw UserFacingError("Smoke: the dedicated fixture moved or is obscured")
        }
        func wait(_ step: String, seconds: TimeInterval = 4, until ready: () -> Bool) throws {
            let end = Date().addingTimeInterval(seconds)
            while !ready() {
                guard Date() < end else { throw UserFacingError("Smoke: timed out waiting for \(step), active=\(NSApp.isActive), key=\(NSApp.keyWindow != nil)") }
                try requireFixture()
                while let event = NSApp.nextEvent(matching: .appKitDefined, until: .distantPast, inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            }
        }
        func selectControl(scrolling: Bool) throws -> (NSWindow, CGRect) {
            try requireFixture()
            service.capture(pasteboard: board)
            try wait("frozen screenshot") { RegionCaptureController.active?.windows.isEmpty == false }
            guard let view = RegionCaptureController.active?.windows.compactMap({ $0.contentView as? RegionCaptureWorkspace })
                .first(where: { $0.display.id == display.id }), let window = view.window else {
                throw UserFacingError("Smoke: no capture workspace on the fixture's display")
            }
            window.makeKeyAndOrderFront(nil)
            try wait("selection focus") { window.isKeyWindow }
            let point = CGPoint(x: frame.midX, y: scrolling ? frame.midY : frame.minY + 30)
            view.mouseMoved(with: mouse(.mouseMoved, point, window))
            try wait(scrolling ? "AX scroll area" : "AX button") { view.hoveredControl?.contains(point) == true }
            guard let hit = view.hoveredControl, frame.contains(hit),
                  scrolling ? (hit.width > frame.width / 2 && hit.height > frame.height / 2 && hit.minY > frame.minY + 44)
                            : (hit.width > 80 && hit.width <= 230 && hit.height < 50) else {
                throw UserFacingError("Smoke: control selection resolved to the wrong part of the fixture")
            }
            if !scrolling {
                let end = CGPoint(x: point.x + 64, y: point.y + 32)
                NSApp.sendEvent(mouse(.leftMouseDown, point, window))
                NSApp.sendEvent(mouse(.leftMouseDragged, end, window))
                NSApp.sendEvent(mouse(.leftMouseUp, end, window))
                guard view.selection == CGRect(origin: point, size: CGSize(width: 64, height: 32)) else {
                    throw UserFacingError("Smoke: control detection intercepted a manual drag")
                }
                view.reselect()
                view.mouseMoved(with: mouse(.mouseMoved, point, window))
                try wait("control hover after reselect") { view.hoveredControl == hit }
            }
            NSApp.sendEvent(mouse(.leftMouseDown, point, window))
            NSApp.sendEvent(mouse(.leftMouseUp, point, window))
            guard let pixels = view.document.captureRegion, pixels == display.localPixels(from: hit) else {
                throw UserFacingError("Smoke: clicking the AX highlight did not select its native pixel bounds")
            }
            key(124, "\u{f703}", window)
            let moved = pixels.offsetBy(dx: 1, dy: 0)
            guard view.document.captureRegion == moved else {
                throw UserFacingError("Smoke: Right did not move the selected control one pixel")
            }
            key(124, "\u{f703}", window, .command)
            guard view.document.captureRegion?.maxX == moved.maxX + 1 else {
                throw UserFacingError("Smoke: Command-Right did not expand the right edge")
            }
            key(124, "\u{f703}", window, .shift)
            guard view.document.captureRegion == moved, let selection = view.selection, frame.contains(selection) else {
                throw UserFacingError("Smoke: Shift-Right did not restore the selected control")
            }
            try requireFixture()
            return (window, moved)
        }
        func checkPin(_ window: NSWindow, pixels: CGSize, scrolling: Bool) throws -> (PinnedImagePanel, CGSize) {
            try requireFixture()
            key(49, " ", window)
            key(49, " ", window, type: .keyUp)
            try wait("pinned screenshot") { !service.busy && service.pins.count == (scrolling ? 2 : 1) }
            guard let newPin = service.pins.last, newPin.isPresenting || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                throw UserFacingError("Smoke: missing screenshot to pin transition")
            }
            try wait("pin transition") { !newPin.isPresenting && newPin.alphaValue == 1 }
            guard let pin = service.pins.last, pin.isVisible, pin.image.size == pixels, !requestedEditor, !main.isVisible,
                  let png = board.data(forType: .png), png == pin.image.png,
                  let file = service.recent.first(where: { $0.lastPathComponent.hasPrefix(scrolling ? "Long-" : "Shot-") }),
                  try Data(contentsOf: file) == png else {
                throw UserFacingError("Smoke: pin, saved file and isolated clipboard differ or main window reopened")
            }
            let original = pin.frame.size
            try wheel(pin, delta: 1, command: false)
            let zoomed = pin.frame.size
            guard zoomed.width > original.width, pin.alphaValue == 1 else {
                throw UserFacingError("Smoke: wheel did not zoom the pinned image")
            }
            try wheel(pin, delta: -1, command: true)
            guard pin.alphaValue > 0, pin.alphaValue < 1, pin.frame.size == zoomed else {
                throw UserFacingError("Smoke: Command-wheel did not independently adjust opacity")
            }
            return (pin, original)
        }

        let (region, button) = try selectControl(scrolling: false)
        let (firstPin, _) = try checkPin(region, pixels: button.size, scrolling: false)
        let previousSize = firstPin.frame.size, previousAlpha = firstPin.alphaValue
        print("PASS: live native button → single-click selection → pixel adjustments → Space → zoom and opacity on an independent pin")

        func startLongCapture(size: CGSize? = nil, markFirstScreen: Bool = false) throws -> (ScrollingCaptureController, CGRect, NSWindow) {
            let (window, fullViewport) = try selectControl(scrolling: true)
            guard !firstPin.isVisible else { throw UserFacingError("Smoke: previous pin covers the long capture") }
            guard let view = window.contentView as? RegionCaptureWorkspace else { throw UserFacingError("Smoke: missing region") }
            var viewport = fullViewport
            if let size {
                // Place a native-pixel selection inside the fixture with fractional Retina edges.
                viewport = CGRect(x: fullViewport.minX + 12, y: fullViewport.minY + 15,
                                  width: min(size.width, fullViewport.width - 25), height: min(size.height, fullViewport.height - 31))
                view.document.captureRegion = viewport
                view.refreshSelection()
            }
            try requireFixture()
            guard let originalPointer = CGEvent(source: nil)?.location, CGPreflightPostEventAccess() else {
                throw UserFacingError("Smoke: first wheel forwarding requires Accessibility permission")
            }
            let point = CGPoint(x: frame.midX, y: frame.midY)
            if markFirstScreen {
                view.canvas.imageText.showText(translate: false)
                window.sendEvent(RegionCaptureSmokeChecks.wheel(in: window, at: point))
                guard service.scrollingController == nil, window.isVisible, view.canvas.imageText.dismiss() else {
                    throw UserFacingError("Smoke: scrolling dismissed an open OCR result or started capture")
                }
                try wait("selection focus after OCR") { window.isKeyWindow }
                view.document.add(.init(tool: .rectangle, points: [.init(x: viewport.midX, y: viewport.midY),
                    .init(x: viewport.midX + 80, y: viewport.midY + 40)], color: .red, width: 3))
            }
            let fixtureCenter = CGPoint(x: fixture.bounds.midX.rounded(), y: fixture.bounds.midY.rounded())
            guard CGWarpMouseCursorPosition(fixtureCenter) == .success else { throw UserFacingError("Smoke: cannot point at the fixture") }
            defer { if CGEvent(source: nil)?.location == fixtureCenter { CGWarpMouseCursorPosition(originalPointer) } }
            window.sendEvent(RegionCaptureSmokeChecks.wheel(in: window, at: point))
            guard let capture = service.scrollingController else { throw UserFacingError("Smoke: wheel did not start long capture") }
            try wait("stitching \(viewport.size) after a single wheel event", seconds: 12) { capture.started && capture.count > 1 }
            return (capture, viewport, window)
        }

        let priorBoard = board.changeCount, priorFiles = service.recent
        let (reversible, originalRegion, originalWindow) = try startLongCapture(markFirstScreen: true)
        reversible.annotate()
        try wait("long editor before returning to selection") { reversible.editorWindow?.isKeyWindow == true }
        guard let longEditor = reversible.editorWindow, let draft = (longEditor.contentView as? ScrollingAnnotationWorkspace)?.canvas.document,
              !originalWindow.isVisible, draft.marks.count == 1, draft.canUndo else {
            throw UserFacingError("Smoke: first-screen annotation or undo was lost on the first wheel tick")
        }
        draft.undo()
        guard draft.marks.isEmpty, draft.image?.size.height == CGFloat(reversible.height) else {
            throw UserFacingError("Smoke: undo restored an earlier viewport instead of keeping the long image")
        }
        let stitchedHeight = reversible.height
        key(53, "\u{1b}", longEditor)
        try wait("Esc from editor to scrolling") { reversible.editorWindow == nil }
        guard service.scrollingController === reversible, reversible.hasVisibleCaptureMask,
              !originalWindow.isVisible, reversible.height == stitchedHeight, draft.marks.isEmpty else {
            throw UserFacingError("Smoke: Esc from annotation discarded the stitched image or returned too far")
        }
        // Use the in-app return action while the fixture owns keyboard focus.
        reversible.returnToSelection()
        try wait("return to the frozen region") { service.scrollingController == nil && originalWindow.isKeyWindow }
        guard let original = originalWindow.contentView as? RegionCaptureWorkspace,
              original.document.captureRegion == originalRegion, original.document.marks.count == 1, original.document.canUndo,
              service.busy, !firstPin.isVisible, !reversible.hasVisibleCaptureMask, reversible.editorWindow == nil,
              board.changeCount == priorBoard, service.recent == priorFiles else {
            throw UserFacingError("Smoke: Esc lost the editable region or published the unfinished long capture")
        }
        original.document.undo()
        guard original.document.marks.isEmpty, original.document.captureRegion == originalRegion else {
            throw UserFacingError("Smoke: the restored region did not keep its independent undo history")
        }
        key(53, "\u{1b}", originalWindow)
        try wait("Esc to cancel restored selection") { !service.busy && firstPin.isVisible }
        print("PASS: OCR blocks wheel capture; automatic scrolling preserves undo; Esc keeps the long image, Return to Selection restores the editable region, Esc cancels without output")

        for (size, steps) in [(CGSize(width: 1303, height: 994), 1), (CGSize(width: 1465, height: 1122), 3),
                              (CGSize(width: 1304, height: 995), 1)] {
            let (capture, selection, _) = try startLongCapture(size: size)
            for step in 1..<steps {
                ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
                try wait("appending scroll \(step + 1)") { capture.count == step + 2 }
            }
            capture.finish()
            try wait("saving the stitched image") { !service.busy }
            let expected = CGSize(width: selection.width, height: selection.height + CGFloat(steps * 120) * display.scale)
            guard let png = board.data(forType: .png), let bitmap = NSBitmapImageRep(data: png),
                  bitmap.pixelsWide == Int(expected.width), bitmap.pixelsHigh == Int(expected.height),
                  let file = service.recent.first(where: { $0.lastPathComponent.hasPrefix("Long-") }),
                  try Data(contentsOf: file) == png else {
                throw UserFacingError("Smoke: wheel capture \(selection.size) did not save and copy \(expected)")
            }
            print("PASS: wheel capture \(selection.size) → PNG \(expected) with exact native width and scroll distance")
        }

        let (controller, viewport, _) = try startLongCapture()
        controller.annotate()
        try wait("long editor focus") { controller.editorWindow?.isKeyWindow == true }
        guard let editor = controller.editorWindow, let workspace = editor.contentView as? ScrollingAnnotationWorkspace,
              !controller.registeredSpaceShortcut else {
            throw UserFacingError("Smoke: long screenshot editor is missing or Space is still registered globally")
        }
        let canvas = workspace.canvas, area = workspace.canvas.visibleRect
        canvas.document.tool = .redact
        let start = canvas.convert(CGPoint(x: area.midX - 32, y: area.midY - 12), to: nil)
        let end = canvas.convert(CGPoint(x: area.midX + 32, y: area.midY + 12), to: nil)
        NSApp.sendEvent(mouse(.leftMouseDown, start, editor))
        NSApp.sendEvent(mouse(.leftMouseDragged, end, editor))
        NSApp.sendEvent(mouse(.leftMouseUp, end, editor))
        let expected = CGSize(width: viewport.width, height: CGFloat(controller.height))
        let (secondPin, initialSize) = try checkPin(editor, pixels: expected, scrolling: true)
        guard service.document.marks.first?.tool == .redact, service.pins.first === firstPin, firstPin !== secondPin,
              firstPin.isVisible, firstPin.frame.size == previousSize, firstPin.alphaValue == previousAlpha,
              !controller.hasVisibleCaptureMask, controller.editorWindow == nil, !main.isVisible else {
            throw UserFacingError("Smoke: long capture lost its annotation, previous pin, or overlay cleanup")
        }
        let zoomed = secondPin.frame.size
        let center = CGPoint(x: zoomed.width / 2, y: zoomed.height / 2)
        secondPin.sendEvent(mouse(.leftMouseDown, center, secondPin, clicks: 2))
        secondPin.sendEvent(mouse(.leftMouseUp, center, secondPin, clicks: 2))
        guard secondPin.frame.size == initialSize, secondPin.alphaValue == 1,
              firstPin.frame.size == previousSize, firstPin.alphaValue == previousAlpha else {
            throw UserFacingError("Smoke: pin reset expected \(initialSize) after zoom to \(zoomed), got \(secondPin.frame.size) at opacity \(secondPin.alphaValue)")
        }
        print("PASS: dragging from a highlighted control still manually selects; double-click resets only the chosen pin")
        print("PASS: live scroll area → pixel adjustments → one wheel tick without Tab → \(controller.count) frames → annotation → Space → zoom and opacity; first pin restored, main panel hidden")

        let originalMarks = service.document.marks
        for pin in [firstPin, secondPin] {
            let other = pin === firstPin ? secondPin : firstPin
            let image = pin.image, otherImage = other.image, frame = pin.frame, alpha = pin.alphaValue
            let prefix = pin === firstPin ? "Shot-" : "Long-"
            guard let file = service.recent.first(where: { $0.lastPathComponent.hasPrefix(prefix) }) else {
                throw UserFacingError("Smoke: missing original capture for pin editing")
            }
            func choose(_ title: String) throws {
                let click = mouse(.rightMouseDown, CGPoint(x: frame.width / 2, y: frame.height / 2), pin)
                guard let menu = pin.contentView?.menu(for: click), let item = menu.item(withTitle: title), item.isEnabled else {
                    throw UserFacingError("Smoke: missing pin context menu action \(title)")
                }
                menu.performActionForItem(at: menu.index(of: item))
            }
            func edit() throws -> CanvasView {
                try choose("编辑")
                try wait("pin editor focus") { pin.isKeyWindow && pin.contentView is ScrollingAnnotationWorkspace }
                guard let canvas = (pin.contentView as? ScrollingAnnotationWorkspace)?.canvas,
                      canvas.document !== service.document, canvas.document.image?.size == image.size else {
                    throw UserFacingError("Smoke: pin editing did not use a separate native-resolution canvas")
                }
                return canvas
            }
            try choose("复制")
            guard let png = board.data(forType: .png), png == image.png else {
                throw UserFacingError("Smoke: pin copy lost native pixels or copied another pin")
            }
            let canvas = try edit(), area = canvas.visibleRect, draft = canvas.document
            let before = draft.marks
            guard before == (pin === firstPin ? [] : originalMarks) else {
                throw UserFacingError("Smoke: pin flattened previously editable capture annotations")
            }
            draft.tool = .rectangle
            let p = canvas.convert(CGPoint(x: area.minX + area.width * 0.1, y: area.minY + area.height * 0.2), to: nil)
            let q = canvas.convert(CGPoint(x: area.minX + area.width * 0.3, y: area.minY + area.height * 0.7), to: nil)
            pin.sendEvent(mouse(.leftMouseDown, p, pin))
            pin.sendEvent(mouse(.leftMouseDragged, q, pin))
            pin.sendEvent(mouse(.leftMouseUp, q, pin))
            let changed = draft.marks
            key(6, "z", pin, .command)
            guard changed.count == before.count + 1, changed.last?.tool == .rectangle, draft.marks == before else {
                throw UserFacingError("Smoke: pin drawing or undo failed")
            }
            key(6, "z", pin, [.command, .shift])
            key(36, "\r", pin)
            guard let updated = pin.image.png, updated != png, pin.image.size == image.size,
                  pin.frame == frame, pin.alphaValue == alpha else {
                throw UserFacingError("Smoke: accepting pin edits lost the annotation, native dimensions or presentation")
            }
            try choose("复制")
            guard board.data(forType: .png) == updated else { throw UserFacingError("Smoke: pin copied stale pixels") }
            let reopened = try edit().document
            guard reopened.marks == changed else { throw UserFacingError("Smoke: accepted pin edits were flattened") }
            reopened.select(changed.last?.id)
            key(51, "\u{7f}", pin)
            key(53, "\u{1b}", pin)
            guard reopened.marks == before, pin.isVisible, !(pin.contentView is ScrollingAnnotationWorkspace),
                  pin.image.png == updated, board.data(forType: .png) == updated, try Data(contentsOf: file) == png,
                  service.document.marks == originalMarks, other.image === otherImage, service.pins.count == 2,
                  !main.isVisible, !requestedEditor else {
                throw UserFacingError("Smoke: cancelled pin edit affected the pin, clipboard, original or another window")
            }
            print("PASS: \(prefix)pin context menu copies original and edited PNG, edits and reopens annotations, cancels without affecting the source or other pin")
        }
    }

    private static func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ window: NSWindow, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
    }
    private static func key(_ code: UInt16, _ text: String, _ window: NSWindow, _ modifiers: NSEvent.ModifierFlags = [],
                            type: NSEvent.EventType = .keyDown) {
        NSApp.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: text,
                                         charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }
    private static func wheel(_ panel: PinnedImagePanel, delta: Int32, command: Bool) throws {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)
        else { throw UserFacingError("Smoke: unable to create a local wheel event") }
        event.flags = command ? [.maskCommand] : []
        panel.sendEvent(NSEvent(cgEvent: event)!)
    }
}
