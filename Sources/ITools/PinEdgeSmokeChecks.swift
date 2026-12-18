import AppKit
import IToolsCore

enum PinEdgeSmokeChecks {
    static func verifyOverview(model: AppModel, window: NSWindow) throws {
        guard model.captureEnabled else { return }
        model.page = .overview
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        let count = NSPasteboard.general.changeCount
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let space = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, characters: " ",
                                               charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) else {
                throw UserFacingError("Smoke: cannot make practice Space event")
            }
            window.sendEvent(space)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        guard let pin = model.capture.lessonPin, pin.isVisible, pin.temporary,
              NSPasteboard.general.changeCount == count else {
            throw UserFacingError("Smoke: overview Space did not post a private practice pin")
        }
        pin.close()
        print("PASS: Space in the native overview creates a temporary practice pin without touching the clipboard")
    }

    static func verifyGroup(model: AppModel, image: NSImage) throws {
        let service = model.capture
        let board = NSPasteboard.withUniqueName()
        let count = NSPasteboard.general.changeCount
        defer {
            service.pins.forEach { $0.close() }
            board.releaseGlobally()
        }
        service.pinLesson(from: nil)
        service.pinLesson(from: nil)
        guard let first = service.lessonPin, service.pins.count == 1 else {
            throw UserFacingError("Smoke: missing or duplicate practice pin")
        }
        try service.acceptRegionCapture(AnnotationDocument(image: image), disposition: .temporaryPin, pasteboard: board)
        RunLoop.main.run(until: Date().addingTimeInterval(0.32))
        first.alphaValue = 0.65
        let frame = first.frame
        model.performCommand("capture.togglePins")
        guard service.hiddenPins.count == 2, !service.pins.contains(where: { $0.isVisible }) else {
            throw UserFacingError("Smoke: hide group failed")
        }
        try service.acceptRegionCapture(AnnotationDocument(image: image), disposition: .temporaryPin, pasteboard: board)
        guard !first.isVisible, service.pins.last?.isVisible == true, service.hiddenPins.count == 2 else {
            throw UserFacingError("Smoke: new pin exposed an earlier group")
        }
        service.restoreHiddenPins()
        model.performCommand("capture.togglePins")
        model.performCommand("capture.togglePins")
        guard service.pins.allSatisfy({ $0.isVisible }), service.hiddenPins.isEmpty, first.frame == frame,
              abs(first.alphaValue - 0.65) < 0.01, NSPasteboard.general.changeCount == count else {
            throw UserFacingError("Smoke: group restore lost pin state or touched the general pasteboard")
        }
        first.close()
        guard service.lessonPin == nil, service.pins.count == 2 else {
            throw UserFacingError("Smoke: ending the exercise affected other pins")
        }
        print("PASS: practice and temporary pins survive group hide, mixed restore, shortcut toggle and selective close")
        service.pins.forEach { $0.close() }
        try checkHiddenPlacement(service, board: board)
        service.pins.forEach { $0.close() }
        try checkList(service, board: board)
    }

    private static func checkList(_ service: CaptureService, board: NSPasteboard) throws {
        func files() -> Set<String> {
            Set(FileManager.default.enumerator(atPath: Storage.root.path)?.allObjects as? [String] ?? [])
        }
        let before = files(), version = board.changeCount
        let labels = ["商品 A", "商品 B", "商品 C", "商品 D", "合同甲", "合同乙", "图例 1", "图例 2", "图例 3"]
        for label in labels {
            let sample = NSImage(size: NSSize(width: 160, height: 80))
            sample.lockFocus()
            NSColor.white.setFill(); NSRect(origin: .zero, size: sample.size).fill()
            (label as NSString).draw(at: NSPoint(x: 16, y: 24), withAttributes: [.foregroundColor: NSColor.black])
            sample.unlockFocus()
            try service.acceptRegionCapture(AnnotationDocument(image: sample), disposition: .temporaryPin, pasteboard: board)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let pins = service.pins
        let area = NSScreen.screens.min(by: { $0.frame.minX < $1.frame.minX })!.visibleFrame
        let point = CGPoint(x: area.minX + 4, y: area.midY)
        pins[2].edge.track(startX: area.midX, point: point, pressed: false)
        pins[5].listNote = "仅在内存中的备注"
        service.showPinList()
        guard let list = service.pinList, list.isVisible, list.items.map(\.id) == Array(1...9),
              list.items.allSatisfy({ $0.preview != nil && $0.location.contains("显示器") }),
              list.items[2].location.contains("已收纳"), list.items[5].note == pins[5].listNote,
              list.items[0].note.isEmpty else { throw UserFacingError("Smoke: missing pin list display, shelf, preview or manual note") }
        service.togglePins()
        guard service.pinList == nil, !list.isVisible else { throw UserFacingError("Smoke: hide-all left the pin list visible") }
        for target in [2, 5, 8] {
            service.showPinList()
            guard let hidden = service.pinList, hidden.items.allSatisfy({ $0.preview == nil && $0.note.isEmpty }),
                  !pins.contains(where: \.isVisible) else { throw UserFacingError("Smoke: hidden list exposed content") }
            func press(_ key: UInt16) throws {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: hidden.windowNumber, context: nil, characters: "",
                                                   charactersIgnoringModifiers: "", isARepeat: false, keyCode: key) else {
                    throw UserFacingError("Smoke: cannot create pin-list key event")
                }
                hidden.sendEvent(event)
            }
            if target == 8 { try press(126) } else { for _ in 0..<target { try press(125) } }
            guard hidden.selected.pin === pins[target] else { throw UserFacingError("Smoke: pin list selected the wrong row") }
            try press(36)
            guard service.pinList == nil, service.hiddenPins.count == 8, pins.filter(\.isVisible) == [pins[target]],
                  !pins[target].isShelved else { throw UserFacingError("Smoke: Return did not restore only the chosen pin") }
            service.togglePins()
        }
        pins.forEach { $0.close() }
        guard service.pins.isEmpty, pins[5].listNote.isEmpty, files() == before, board.changeCount == version else {
            throw UserFacingError("Smoke: temporary pin list persisted a file, note or pasteboard change")
        }
        print("PASS: nine temporary pins, shelf status, hidden previews and notes, arrows and Return selectively restore product, contract and figure")
    }

    private static func checkHiddenPlacement(_ service: CaptureService, board: NSPasteboard) throws {
        func add() throws -> PinnedImagePanel {
            try service.acceptRegionCapture(AnnotationDocument(image: PinLessonImage.sample), disposition: .temporaryPin, pasteboard: board)
            guard let pin = service.pins.last else { throw UserFacingError("Smoke: missing temporary pin") }
            return pin
        }
        let first = try add()
        guard let visible = first.screen?.visibleFrame.insetBy(dx: 6, dy: 6),
              first.occupiedFrame.minX == visible.minX, first.occupiedFrame.maxY == visible.maxY else {
            throw UserFacingError("Smoke: first pin did not target the top-left of the usable screen")
        }
        service.togglePins()
        let second = try add()
        service.restoreHiddenPins()
        let third = try add()
        let frames = service.pins.map(\.occupiedFrame)
        guard first.occupiedFrame.intersection(second.occupiedFrame).isEmpty,
              frames.prefix(2).allSatisfy({ !$0.intersects(third.occupiedFrame) }) else {
            throw UserFacingError("Smoke: hidden pin lost its reserved space")
        }
        service.togglePins()
        let fourth = try add()
        service.restoreHiddenPins()
        guard Array(service.pins.prefix(3).map(\.occupiedFrame)) == frames,
              !frames.contains(fourth.occupiedFrame) else {
            throw UserFacingError("Smoke: cascade covered one of three hidden pins or moved older pins")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard first.frame == frames[0] else {
            throw UserFacingError("Smoke: first pin moved after its entrance animation")
        }
        second.close(); third.close(); fourth.close()
        service.togglePins()
        let moved = try add()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        moved.setFrame(first.frame, display: true)
        let manual = moved.frame
        service.restoreHiddenPins()
        guard moved.frame == manual, !first.frame.intersects(moved.frame) else {
            throw UserFacingError("Smoke: restoring a hidden pin displaced a manually positioned window")
        }
        print("PASS: one or three hidden pins reserve space, the fourth cascades, and manual placement survives restoration")
    }

    private static func checkResultPlacement() throws {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let source = CGRect(x: 420, y: 230, width: 440, height: 260)
        let right = PinnedImagePanel.placement(for: source, within: visible, alongside: [source], titleHeight: 22)
        let left = PinnedImagePanel.placement(for: source, within: visible, alongside: [source, right], titleHeight: 22)
        func panel(_ extra: [CGRect]) -> CGRect {
            CaptureRecognitionPanel.resultFrame(beside: source, size: CGSize(width: 460, height: 340), visible: visible, avoiding: extra)
        }
        let alone = panel([]), pair = panel([right]), crowded = panel([right, left])
        guard alone.minX > source.maxX, pair.maxX < source.minX, pair.intersection(right).isEmpty,
              !crowded.intersects(source), visible.contains(crowded),
              crowded.intersection(right).height < right.height else {
            throw UserFacingError("Smoke: text panel covered a neighbour despite free space or lost source priority")
        }
        print("PASS: OCR and translation panel avoids right-side neighbour, reduces overlap in a crowd and keeps single-pin preference")
    }

    static func run(image: NSImage) throws {
        try checkResultPlacement()
        let display = CGRect(x: -1440, y: -80, width: 1440, height: 900)
        let usable = display.insetBy(dx: 70, dy: 40)
        func side(_ x: CGFloat, _ start: CGFloat = -720, others: [CGRect] = []) -> Bool? {
            PinEdgeSlot.side(startX: start, point: CGPoint(x: x, y: 320), visible: usable, screen: display, others: others)
        }
        guard side(usable.minX) == true, side(usable.maxX) == false,
              side(usable.minX, usable.minX + 3) == nil, side(display.minX) == nil,
              side(usable.maxX, others: [display.offsetBy(dx: display.width, dy: 0)]) == nil else {
            throw UserFacingError("Smoke: pin edge intent, dock or display seam")
        }
        let screens = NSScreen.screens
        guard let screen = screens.min(by: { $0.frame.minX < $1.frame.minX }) else {
            throw UserFacingError("Smoke: no screen for pin shelf")
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let pins = [true, false].map { PinnedImagePanel(image: image, source: AnnotationDocument(image: image),
                                                       pasteboard: board, temporary: $0) }
        defer { pins.forEach { $0.close() } }
        let area = screen.visibleFrame
        let point = CGPoint(x: area.minX + 5, y: area.maxY - 20)
        let first = pins[0], original = first.contentView, originalSize = first.frame.size
        first.alphaValue = 0.7
        for pin in pins {
            pin.orderFrontRegardless()
            pin.setFrameOrigin(point)
            guard !pin.isShelved else { throw UserFacingError("Smoke: programmatic move shelved a pin") }
            pin.edge.track(startX: area.midX, point: point, pressed: true)
            guard !pin.isShelved else { throw UserFacingError("Smoke: drag preview committed before mouse-up") }
            pin.edge.track(startX: area.midX, point: point, pressed: false)
            guard pin.isVisible, pin.isShelved, pin.frame.width <= 34, area.contains(pin.frame) else {
                throw UserFacingError("Smoke: edge release failed to create a visible tab in \(area), got \(pin.frame)")
            }
        }
        let fresh = PinnedImagePanel(image: image, source: AnnotationDocument(image: image), pasteboard: board, sourceFrame: area)
        fresh.place(among: pins)
        defer { fresh.close() }
        guard fresh.frame.minX > first.frame.maxX, fresh.frame.maxY == area.maxY - 6 else {
            throw UserFacingError("Smoke: a top-left shelf tab covered the new pin title bar")
        }
        guard first.frame.intersection(pins[1].frame).isEmpty, let tab = first.contentView as? NSButton,
              let event = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: first.windowNumber, context: nil, eventNumber: 0,
                                                 trackingNumber: 0, userData: nil) else {
            throw UserFacingError("Smoke: adjacent pin tabs overlapped or missing tab")
        }
        first.edge.mouseExited(with: event)
        first.edge.mouseEntered(with: event)
        guard let preview = first.childWindows?.first, preview.isVisible,
              let photo = preview.contentView?.subviews.first as? NSButton,
              tab.accessibilityLabel()?.contains("左侧第 1 张，展开") == true,
              tab.accessibilityLabel()?.contains("临时贴图") == true,
              photo.accessibilityLabel()?.contains("预览，左侧第 1 张") == true else {
            throw UserFacingError("Smoke: missing hover preview or ambiguous edge accessibility labels")
        }
        first.edge.mouseExited(with: event)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard first.childWindows?.first == nil else { throw UserFacingError("Smoke: leaving a pin kept its preview") }
        first.edge.mouseEntered(with: event)
        first.orderOut(nil)
        guard !first.isVisible, first.childWindows?.first == nil else { throw UserFacingError("Smoke: hidden tab leaked a preview") }
        first.orderFrontRegardless()
        let second = pins[1]
        guard let id = screen.captureGeometry?.id, let next = second.contentView as? NSButton,
              let prior = PinEdgeSlot.nearest(display: id, left: true, y: point.y, visible: area, occupied: []),
              let merged = PinEdgeSlot.nearest(display: id, left: false, y: point.y, visible: area, occupied: [prior]) else {
            throw UserFacingError("Smoke: missing edge slots after screen change")
        }
        second.edge.update(to: PinEdgeSlot(display: .max, left: true, frame: second.frame, number: 1))
        second.edge.update(to: merged)
        guard next.title == "2", second.frame == merged.frame, second.title.contains("右侧第 2 张"),
              next.accessibilityLabel()?.contains("右侧第 2 张，展开，显示器 \(merged.displayNumber)，贴图") == true,
              let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: second.windowNumber, context: nil, characters: " ",
                                          charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49) else {
            throw UserFacingError("Smoke: rebased shelf title, button number or accessibility label is stale")
        }
        second.sendEvent(space)
        guard !second.isShelved, first.isShelved else { throw UserFacingError("Smoke: keyboard restored the wrong tab") }
        print("PASS: simulated display merge refreshes slot, side, preview and accessibility names, Space restores the second pin")
        tab.performClick(nil)
        guard first.isVisible, !first.isShelved, first.contentView === original, first.image === image,
              first.title.hasPrefix("仅贴图"), first.styleMask.contains(.resizable),
              first.frame.size == originalSize, abs(first.alphaValue - 0.7) < 0.01 else {
            throw UserFacingError("Smoke: fixed pin did not restore image, title, scale or opacity")
        }
        print("PASS: native pin edge tabs avoid screen seams and Dock, separate, peek, retract, hide and restore on click")
    }
}
