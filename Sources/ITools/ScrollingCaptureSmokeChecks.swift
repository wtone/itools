import AppKit
import IToolsCore

enum ScrollingCaptureSmokeChecks {
    private final class Feed {
        private let lock = NSLock()
        private var image: CGImage
        private var reads = 0
        var readCount: Int { lock.lock(); defer { lock.unlock() }; return reads }
        var delay: TimeInterval = 0
        init(offset: Int = 0) { image = ScrollingCaptureSmokeChecks.image(offset: offset) }
        func set(_ image: CGImage) { lock.lock(); self.image = image; lock.unlock() }
        func read() -> CGImage {
            lock.lock(); reads += 1; let image = image, delay = delay; lock.unlock()
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            return image
        }
    }
    private static func image(offset: Int, blank: Bool = false, footer: Int = 0) -> CGImage {
        let width = 320, height = 240
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            let source = y >= height - footer ? y + 50_000 : y < 30 ? y : x < 90 ? y + 20_000 : offset + y - 30
            let p = (y * width + x) * 4
            for channel in 0..<3 { bytes[p+channel] = blank ? 20 : UInt8((source * (channel * 6 + 7) + x * (channel * 4 + 3)) % 220 + 16) }
        } }
        return ScrollingCaptureController.image(ScrollFrame(width: width, height: height, rgba: bytes))!
            .cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }
    private static func wait(_ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(4)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard condition() else { throw UserFacingError("Smoke: scrolling controller did not advance in time") }
    }
    static func run(destination: URL) throws {
        try checkCaptureShortcuts()
        try checkNativeLayout(destination: destination)
        try checkSelectionHistory()
        try checkLiveAnnotations()
        try checkFooterRedactions()
        try checkTemporaryPins()
        try checkPartialCapture()
        try checkPauseAndLimits()
        let directFeed = Feed(offset: 65)
        let firstViewport = AnnotationDocument(image: NSImage(cgImage: image(offset: 0), size: .zero))
        let direct = ScrollingCaptureController(document: firstViewport, disposition: .pin, frameProvider: { _, _ in directFeed.read() })
        defer { direct.cancel() }
        var directOutput: ScrollingCaptureController.Output?
        direct.prepareSyntheticCheck(autoStart: true) { directOutput = $0 }
        try wait { direct.started && direct.count == 2 && !direct.processing }
        direct.finish(); try wait { directOutput != nil }
        guard directOutput?.frames == 2, directOutput?.document.image?.size.height == 305, directOutput?.disposition == .pin else {
            throw UserFacingError("Smoke: wheel start lost the frozen first viewport, scrolled frame or pin choice")
        }
        print("PASS: first live sample already scrolled; frozen viewport and pin choice survive the wheel handoff")

        let retryLock = NSLock(); var attempts = 0
        let retry = ScrollingCaptureController(frameProvider: { _, _ in
            retryLock.lock(); attempts += 1; let current = attempts; retryLock.unlock()
            return current == 1 ? nil : image(offset: 0)
        })
        defer { retry.cancel() }
        var stationary: ScrollingCaptureController.Output?
        retry.prepareSyntheticCheck(autoStart: true) { stationary = $0 }
        try wait { retry.paused && !retry.processing }
        guard !retry.started, retry.count == 0 else { throw UserFacingError("Smoke: failed first frame started capture") }
        retry.retryFirstSample()
        try wait { retry.started && retry.count == 1 && !retry.processing }
        try wait { retry.message.contains("未新增内容") && retry.message.contains("保存当前区域") }
        guard retry.count == 1, retry.height == 240, retry.lastGrowth == 0, !retry.paused else {
            throw UserFacingError("Smoke: stationary viewport counted as growth or paused the capture")
        }
        retry.finish()
        try wait { stationary != nil }
        guard stationary?.frames == 1, stationary?.document.image?.size == CGSize(width: 320, height: 240) else {
            throw UserFacingError("Smoke: stationary capture lost the original region")
        }
        print("PASS: unreadable first frame is retryable; a stationary page offers the original region without duplicate rows")

        let feed = Feed()
        let controller = ScrollingCaptureController(frameProvider: { _, _ in feed.read() })
        defer { controller.cancel() }
        var output: ScrollingCaptureController.Output?
        controller.prepareSyntheticCheck { output = $0 }
        try wait { controller.count == 1 && !controller.processing }
        controller.begin(); feed.set(image(offset: 65))
        try wait { controller.count == 2 && !controller.processing }
        guard controller.height == 305, controller.lastGrowth == 65 else {
            throw UserFacingError("Smoke: progress should show only the newly stitched rows as growth")
        }
        feed.set(image(offset: 40))
        try wait { controller.needsRealignment && !controller.processing }
        guard controller.count == 2, controller.height == 305, controller.message.contains("向上") else {
            throw UserFacingError("Smoke: reversed scrolling changed the image or lost its direction hint")
        }
        feed.set(image(offset: 65))
        try wait { !controller.needsRealignment && !controller.processing }
        guard controller.count == 2, controller.lastGrowth == 65 else {
            throw UserFacingError("Smoke: realignment appended the last viewport twice")
        }
        print("PASS: stationary viewport shows scroll guidance, real growth reports +65 px, reverse and return preserve two segments")
        feed.set(image(offset: 130))
        controller.finish() // Finish before the next timer tick: the final image must still be sampled.
        try wait { output != nil }
        guard output?.frames == 3, output?.document.image?.size.height == 370 else { throw UserFacingError("Smoke: finish discarded the last scrolled viewport") }
        try output!.document.image!.png!.write(to: destination.appendingPathComponent("scroll-session-final.png"))
        print("PASS: real manual capture timer adds scrolled frames with fixed sidebar; finishing samples the latest viewport before export")

        let recovery = Feed()
        let recovering = ScrollingCaptureController(frameProvider: { _, _ in recovery.read() })
        defer { recovering.cancel() }
        var recovered: ScrollingCaptureController.Output?
        recovering.prepareSyntheticCheck(autoStart: true) { recovered = $0 }
        try wait { recovering.started && !recovering.processing }
        let initialMessage = recovering.message
        recovery.set(image(offset: 0, blank: true))
        try wait { recovering.message != initialMessage && !recovering.processing }
        guard !recovering.paused, recovering.started, recovering.count == 1 else { throw UserFacingError("Smoke: failed alignment permanently paused capture") }
        recovery.set(image(offset: 65))
        try wait { recovering.count == 2 && !recovering.processing }
        recovering.finish()
        try wait { recovered != nil }
        guard recovered?.frames == 2, recovered?.document.image?.size.height == 305 else { throw UserFacingError("Smoke: manual capture did not recover") }
        print("PASS: manual capture ignores unmatched content and recovers when scrolling returns to overlapping rows")

        let delayed = Feed(); delayed.delay = 0.12
        let pending = ScrollingCaptureController(frameProvider: { _, _ in delayed.read() })
        defer { pending.cancel() }
        var final: ScrollingCaptureController.Output?
        pending.prepareSyntheticCheck { final = $0 }
        try wait { pending.count == 1 && !pending.processing }
        pending.begin()
        try wait { pending.processing }
        delayed.set(image(offset: 65)); pending.finish()
        try wait { final != nil }
        guard final?.frames == 2, final?.document.image?.size.height == 305 else { throw UserFacingError("Smoke: finish during sampling used a stale frame") }
        print("PASS: finishing during an in-flight sample waits and captures a fresh final frame; no desktop or general pasteboard accessed")
    }

    private final class TestHotKeys: HotKeyRegistering {
        var bindings: [UInt32: (key: UInt32, modifiers: UInt32, run: () -> Void)] = [:]
        var pinRegistrations = 0
        let pin = KeyChord(17, 1)
        func register(_ id: UInt32, key: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> OSStatus {
            if key == pin.key && modifiers == pin.carbonModifiers { pinRegistrations += 1 }
            bindings[id] = (key, modifiers, action)
            return noErr
        }
        func unregister(_ id: UInt32) { bindings.removeValue(forKey: id) }
        var pinAction: (() -> Void)? {
            bindings.values.first { $0.key == pin.key && $0.modifiers == pin.carbonModifiers }?.run
        }
    }

    private static func checkCaptureShortcuts() throws {
        let keys = TestHotKeys(), manager = ShortcutManager(hotKeys: keys)
        manager.preferences.reset()
        manager.start()
        let persistent = Set(keys.bindings.keys)
        let editor = ShortcutEditor(manager: manager)
        let feed = Feed(), document = AnnotationDocument()
        let controller = ScrollingCaptureController(document: document, frameProvider: { _, _ in feed.read() })
        let board = NSPasteboard.withUniqueName()
        defer { controller.cancel(); manager.stop(); board.releaseGlobally() }
        board.clearContents()
        board.setString("original", forType: .string)
        let before = board.changeCount
        var activePID = 41, outputs: [CaptureDisposition] = []
        controller.prepareSyntheticCheck(autoStart: true, shortcuts: (keys, { activePID == 41 })) { output in
            guard let output else { return }
            outputs.append(output.disposition)
            board.clearContents()
            board.setData(output.document.render()!.png!, forType: .png)
        }
        try wait { controller.started && !controller.processing }
        guard let stale = keys.pinAction, let action = manager.preferences.actions.first,
              !persistent.isEmpty, keys.bindings.count == persistent.count + 3 else {
            throw UserFacingError("Smoke: missing temporary pin, space or escape shortcut")
        }
        editor.begin(action)
        guard keys.bindings.count == 3, keys.pinAction != nil else {
            throw UserFacingError("Smoke: editing a permanent shortcut unregistered a capture shortcut")
        }
        editor.cancel()
        controller.updateCaptureShortcuts()
        guard keys.pinRegistrations == 1, keys.bindings.count == persistent.count + 3 else {
            throw UserFacingError("Smoke: shortcut rebuild or same-application focus change duplicated a binding")
        }
        activePID = 42
        stale() // A queued callback can arrive before the activation observer runs.
        controller.updateCaptureShortcuts()
        guard keys.pinAction == nil, Set(keys.bindings.keys) == persistent, !controller.finishing,
              outputs.isEmpty, board.changeCount == before else {
            throw UserFacingError("Smoke: another application lost Command-T or received the capture")
        }
        activePID = 41
        controller.updateCaptureShortcuts()
        controller.updateCaptureShortcuts()
        guard let restored = keys.pinAction, keys.pinRegistrations == 2 else {
            throw UserFacingError("Smoke: returning to the source did not restore Command-T exactly once")
        }
        controller.togglePause()
        controller.annotate()
        try wait { controller.editorWindow != nil }
        document.beginTextEditing()
        restored()
        controller.pinSelection(as: .pin)
        guard keys.pinAction == nil, !controller.finishing, outputs.isEmpty, board.changeCount == before else {
            throw UserFacingError("Smoke: inline editing triggered capture delivery")
        }
        document.commitTextEditing(cancelled: true)
        controller.resumeCapture()
        guard let pin = keys.pinAction else { throw UserFacingError("Smoke: leaving annotation did not restore Command-T") }
        pin(); pin()
        try wait { !outputs.isEmpty }
        guard outputs == [.pin], board.data(forType: .png) != nil, Set(keys.bindings.keys) == persistent else {
            throw UserFacingError("Smoke: repeated pin delivered twice or leaked temporary shortcuts")
        }
        print("PASS: synthetic app switch releases Command-T, Space and Esc; shortcut editing, text editing and repeated activation preserve one pin")
    }

    private static func checkPauseAndLimits() throws {
        let feed = Feed()
        let service = CaptureService(), board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let controller = ScrollingCaptureController(frameProvider: { _, _ in feed.read() })
        defer { controller.cancel() }
        var time: TimeInterval = 0
        var writes = 0, copies = 0
        var output: ScrollingCaptureController.Output?
        var exportError: Error?
        controller.prepareSyntheticCheck(autoStart: true, now: { time }) { result in
            guard let result else { return }
            output = result
            do {
                try service.acceptRegionCapture(result.document, scrollingFrames: result.frames, disposition: result.disposition,
                                                pasteboard: board, write: { _, _ in writes += 1 },
                                                copy: { _, _ in copies += 1; return true })
            } catch { exportError = error }
        }
        try wait { controller.started && !controller.processing }
        time = 179
        controller.togglePause()
        let reads = feed.readCount, preview = controller.preview
        feed.set(image(offset: 65))
        time += 5
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        guard controller.paused, !controller.limitReached, !controller.finishing, preview === controller.preview,
              feed.readCount == reads, writes == 0, copies == 0, output == nil else {
            throw UserFacingError("Smoke: manual pause crossed 180 s and sampled or exported the changed viewport")
        }
        controller.annotate()
        guard controller.editorWindow != nil else { throw UserFacingError("Smoke: paused capture could not annotate") }
        time += 10
        controller.resumeCapture()
        try wait { controller.count == 2 && !controller.processing }
        let resumedReads = feed.readCount
        time += 1
        feed.set(image(offset: 130))
        try wait { controller.limitReached }
        guard controller.paused, controller.height == 305, feed.readCount == resumedReads,
              writes == 0, copies == 0, output == nil else {
            throw UserFacingError("Smoke: active time limit appended a frame or automatically saved/copied")
        }
        controller.finish()
        if let exportError { throw exportError }
        guard writes == 1, copies == 1, feed.readCount == resumedReads, output?.frames == 2 else {
            throw UserFacingError("Smoke: explicit save at the limit must export the existing rows exactly once")
        }

        let limitedFeed = Feed()
        let limited = ScrollingCaptureController(frameProvider: { _, _ in limitedFeed.read() })
        defer { limited.cancel() }
        var pin: ScrollingCaptureController.Output?
        limited.prepareSyntheticCheck(autoStart: true, pixelLimit: 320 * 240) { pin = $0 }
        try wait { limited.started && !limited.processing }
        limitedFeed.set(image(offset: 65))
        try wait { limited.limitReached }
        let limitedReads = limitedFeed.readCount
        limited.annotate()
        guard let workspace = limited.editorWindow?.contentView as? ScrollingAnnotationWorkspace else {
            throw UserFacingError("Smoke: size limit did not allow annotation")
        }
        workspace.canvas.document.add(Annotation(tool: .rectangle, points: [.init(x: 15, y: 40), .init(x: 95, y: 80)], color: .red, width: 3))
        limited.resumeCapture()
        guard limited.paused, limited.height == 240, pin == nil else { throw UserFacingError("Smoke: size limit resumed or exported") }
        limited.finish(as: .temporaryPin)
        guard let pin, pin.frames == 1, pin.disposition == .temporaryPin, pin.document.marks.count == 1,
              limitedFeed.readCount == limitedReads else { throw UserFacingError("Smoke: size limit lost the reviewed annotation or pin choice") }
        try RegionCaptureSmokeChecks.checkTemporaryPin(pin.document, disposition: pin.disposition, frames: pin.frames)
        print("PASS: 179→184 s pause had zero reads, writes and copies; resumed time and size limits wait for explicit save or temporary pin")
    }

    private static func checkPartialCapture() throws {
        // Rows have unique signatures across a 400 px jump. Keep the fixed header and footer.
        func numbered(_ offset: Int) -> CGImage {
            var frame = ScrollingCaptureController.frame(image(offset: offset, footer: 12))!.rgba
            for y in 30..<228 {
                var seed = UInt32(y + offset)
                for x in 90..<320 {
                    seed = seed &* 1664525 &+ 1013904223
                    frame[(y * 320 + x) * 4 + 1] = UInt8(seed >> 24)
                }
            }
            let numberedImage = ScrollingCaptureController.image(ScrollFrame(width: 320, height: 240, rgba: frame))!
            return numberedImage.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        }
        for retry in [false, true] {
            let feed = Feed()
            feed.set(numbered(0))
            let controller = ScrollingCaptureController(frameProvider: { _, _ in feed.read() })
            defer { controller.cancel() }
            var output: ScrollingCaptureController.Output?
            controller.prepareSyntheticCheck(autoStart: true) { output = $0 }
            try wait { controller.started && !controller.processing }
            feed.set(numbered(60))
            try wait { controller.count == 2 && !controller.processing }
            let preview = controller.preview
            feed.set(numbered(400))
            if retry { try wait { controller.needsRealignment && !controller.processing } }
            controller.finish(as: .temporaryPin)
            try wait { controller.reviewingPartial || output != nil }
            controller.finish(as: .pin)
            guard output == nil, controller.reviewingPartial, controller.height == 300, controller.count == 2,
                  preview != nil, preview === controller.preview else {
                throw UserFacingError("Smoke: an unmatched final viewport was silently exported")
            }
            feed.set(numbered(120))
            if retry {
                controller.retryAlignment()
                try wait { controller.count == 3 && !controller.needsRealignment && !controller.processing }
                controller.finish()
            } else { controller.exportConfirmedPart() }
            try wait { output != nil }
            guard output?.frames == (retry ? 3 : 2), output?.document.image?.size.height == (retry ? 360 : 300),
                  output?.disposition == (retry ? .saveAndCopy : .temporaryPin) else {
                throw UserFacingError("Smoke: partial export resampled or retry retained the previous output action")
            }
        }
        print("PASS: 0→60→400 requires an explicit 300 px partial export or rollback to 120 for a 360 px result")
    }

    private static func checkTemporaryPins() throws {
        for initial in [CaptureDisposition.saveAndCopy, .temporaryPin] {
            let feed = Feed(offset: 65)
            let doc = AnnotationDocument(image: NSImage(cgImage: image(offset: 0), size: .zero))
            let controller = ScrollingCaptureController(document: doc, disposition: initial, frameProvider: { _, _ in feed.read() })
            defer { controller.cancel() }
            var output: ScrollingCaptureController.Output?
            controller.prepareSyntheticCheck(autoStart: true) { output = $0 }
            try wait { controller.started && controller.count == 2 && !controller.processing }
            if initial == .temporaryPin {
                controller.annotate()
                try wait { controller.editorWindow != nil }
                doc.add(Annotation(tool: .rectangle, points: [.init(x: 15, y: 40), .init(x: 95, y: 80)], color: .red, width: 3))
                controller.resumeCapture()
                controller.togglePause(); controller.annotate()
                guard let editor = controller.editorWindow?.contentView as? ScrollingAnnotationWorkspace else {
                    throw UserFacingError("Smoke: temporary pin could not reopen long editor")
                }
                editor.canvas.onSpacePin?()
            } else {
                controller.pinSelection(as: .temporaryPin)
            }
            try wait { output != nil }
            guard let result = output, result.frames == 2, result.document.image?.size.height == 305,
                  result.disposition == .temporaryPin, initial != .temporaryPin || result.document.marks.count == 1 else {
                throw UserFacingError("Smoke: temporary long capture lost privacy, frames or annotations")
            }
            try RegionCaptureSmokeChecks.checkTemporaryPin(result.document, disposition: result.disposition, frames: result.frames)
        }
        print("PASS: temporary long pins from live capture and editor Space preserve privacy after annotation and resume")
    }

    private static func checkFooterRedactions() throws {
        let feed = Feed()
        feed.set(image(offset: 0, footer: 12))
        let document = AnnotationDocument(image: NSImage(cgImage: feed.read(), size: .zero))
        let controller = ScrollingCaptureController(document: document, frameProvider: { _, _ in feed.read() })
        var output: ScrollingCaptureController.Output?
        controller.prepareSyntheticCheck(autoStart: true) { output = $0 }
        defer { controller.cancel() }
        try wait { controller.started && !controller.processing }
        controller.togglePause(); controller.annotate()
        for (i, top) in [11, 12, 13, 16].enumerated() {
            let x = CGFloat(100 + i * 50)
            let points = [CGPoint(x: x, y: 2), CGPoint(x: x + 40, y: CGFloat(top))]
            document.add(.init(tool: .redact, points: i == 2 ? points.reversed() : points, color: .black, width: 2))
        }
        document.undo()
        controller.resumeCapture()
        feed.set(image(offset: 65, footer: 12))
        try wait { controller.count == 2 && !controller.processing }
        controller.togglePause(); controller.annotate()
        document.redo()
        let split = document.marks
        document.undo()
        guard split.count == 6, Set(split.map(\.id)).count == 6, document.marks == Array(split.prefix(4)) else {
            throw UserFacingError("Smoke: undo did not remove both parts of one crossing mask")
        }
        document.redo()
        controller.resumeCapture()
        feed.set(image(offset: 130, footer: 12))
        controller.finish(as: .pin)
        try wait { output != nil }
        let board = NSPasteboard.withUniqueName(), service = CaptureService()
        defer { board.releaseGlobally(); service.pins.first?.close() }
        guard let result = output, result.frames == 3 else { throw UserFacingError("Smoke: missing final footer frame") }
        try service.acceptRegionCapture(result.document, scrollingFrames: result.frames, disposition: result.disposition, pasteboard: board)
        guard let png = board.data(forType: .png), let rep = NSBitmapImageRep(data: png),
              let saved = service.recent.first(where: { $0.lastPathComponent.hasPrefix("Long-") }),
              try Data(contentsOf: saved) == png, service.pins.first?.image.png == png else {
            throw UserFacingError("Smoke: footer export, clipboard and pin differ")
        }
        func black(_ x: Int, _ y: Int) -> Bool {
            guard let c = rep.colorAt(x: x, y: rep.pixelsHigh - 1 - y)?.usingColorSpace(.deviceRGB) else { return false }
            return c.alphaComponent == 1 && c.redComponent == 0 && c.greenComponent == 0 && c.blueComponent == 0
        }
        for x in [120, 170, 220, 270] {
            guard black(x, 6), !black(x, 40), black(x, 142) == (x >= 220) else {
                throw UserFacingError("Smoke: footer or body redaction moved off its original pixels")
            }
        }
        print("PASS: 12 px footer, masks ending at 11/12/13/16 px survive repeated scrolling, undo/redo, PNG, pin and clipboard")
    }

    private static func checkSelectionHistory() throws {
        let screen = CGRect(x: 0, y: 0, width: 320, height: 240)
        let workspace = RegionCaptureWorkspace(display: .init(id: 11, frame: screen, scale: 1), snapshot: image(offset: 0))
        let source = workspace.document
        source.captureRegion = screen
        source.add(Annotation(tool: .rectangle, points: [.init(x: 90, y: 100), .init(x: 150, y: 130)], color: .red, width: 3))
        source.add(Annotation(tool: .redact, points: [.init(x: 90, y: 15), .init(x: 120, y: 30)], color: .black, width: 2))
        source.beginEditing()
        source.captureRegion = CGRect(x: 60, y: 40, width: 200, height: 160)
        source.endEditing(changed: true)
        let arrow = Annotation(tool: .arrow, points: [.init(x: 100, y: 80), .init(x: 180, y: 150)], color: .blue, width: 3)
        source.add(arrow)
        source.undo()
        guard let doc = workspace.selectedDocument(forScrolling: true), doc.canRedo, doc.canUndo,
              doc.image?.size == CGSize(width: 200, height: 160), doc.selectedID == nil,
              doc.marks.count == 1, doc.marks.first?.points.first == CGPoint(x: 30, y: 60) else {
            throw UserFacingError("Smoke: scrolling lost selection history or carried over an offscreen mark")
        }
        let longer = NSImage(size: CGSize(width: 200, height: 225))
        doc.updateScrollingImage(longer, insertions: [(65, 0)])
        doc.undo()
        guard !doc.canUndo, doc.marks.isEmpty, doc.captureRegion == nil, doc.image === longer else {
            throw UserFacingError("Smoke: undo after growth restored a boundary or the frozen display")
        }
        doc.redo()
        guard doc.marks.count == 1, doc.marks.first?.points.first == CGPoint(x: 30, y: 125) else {
            throw UserFacingError("Smoke: redo moved the first mark off its original pixels")
        }
        doc.redo()
        guard !doc.canRedo, doc.marks.count == 2, doc.selectedID == arrow.id, doc.image === longer,
              doc.selected?.points.first == CGPoint(x: 40, y: 105), source.marks.count == 2, source.canRedo else {
            throw UserFacingError("Smoke: scrolling lost pending redo or changed the original selection")
        }
        print("PASS: pre-scroll annotation undo and redo survive growth without hidden marks, region changes or old pixels")
    }

    private static func checkLiveAnnotations() throws {
        let feed = Feed()
        let document = AnnotationDocument(image: NSImage(cgImage: feed.read(), size: .zero))
        let first = Annotation(tool: .rectangle, points: [.init(x: 20, y: 180), .init(x: 80, y: 205)], color: .red, width: 4)
        document.marks = [first]
        let controller = ScrollingCaptureController(document: document, frameProvider: { _, _ in feed.read() })
        var output: ScrollingCaptureController.Output?
        controller.prepareSyntheticCheck(autoStart: true) { output = $0 }
        defer { controller.cancel() }
        try wait { controller.started && !controller.processing }
        feed.set(image(offset: 65)); controller.annotate()
        try wait { controller.editorWindow != nil }
        guard let window = controller.editorWindow, !window.isVisible, window.sharingType == .none,
              let workspace = window.contentView as? ScrollingAnnotationWorkspace, controller.paused, controller.count == 2,
              document.marks.first?.bounds.minY == 245 else { throw UserFacingError("Smoke: annotation did not pause on the latest assembled frame") }
        let canvas = workspace.canvas
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, in view: CanvasView) -> NSEvent {
            let point = view.convert(CGPoint(x: p.x / 2, y: p.y / 2), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        document.tool = .redact
        canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 110, y: 10), in: canvas))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 180, y: 50), in: canvas))
        canvas.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 180, y: 50), in: canvas))
        document.undo()
        feed.set(image(offset: 130))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard controller.count == 2, document.canRedo, document.marks.count == 1 else {
            throw UserFacingError("Smoke: editor continued sampling or lost undo")
        }
        controller.resumeCapture()
        try wait { controller.count == 3 && !controller.processing }
        controller.togglePause(); controller.annotate()
        guard let editor = controller.editorWindow?.contentView as? ScrollingAnnotationWorkspace else { throw UserFacingError("Smoke: cannot re-enter editor from pause") }
        document.redo()
        guard document.image?.size.height == 370, document.marks.count == 2,
              document.marks[0].bounds.minY == 310, abs(document.marks[1].bounds.minY - 75) < 0.01 else {
            throw UserFacingError("Smoke: redo moved marks or restored an earlier long image")
        }
        document.tool = .text
        editor.canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 50, y: 200), in: editor.canvas))
        guard let text = editor.canvas.subviews.compactMap({ $0 as? InlineAnnotationTextView }).first else {
            throw UserFacingError("Smoke: long screenshot did not start inline text")
        }
        text.insertText("长图标注", replacementRange: NSRange(location: 0, length: 0))
        feed.set(image(offset: 195)); controller.finish(as: .pin)
        guard let result = output, result.disposition == .pin, result.document === document, result.frames == 3, document.editingTextID == nil,
              document.marks.last?.text == "长图标注", controller.editorWindow == nil else {
            throw UserFacingError("Smoke: completing from the editor lost text or sampled unreviewed changes")
        }
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let service = CaptureService()
        var opened = false; service.onShow = { opened = true }
        try service.acceptRegionCapture(result.document, scrollingFrames: result.frames, pasteboard: board,
                                        sourceFrame: CGRect(x: 50, y: 50, width: 160, height: 120))
        guard let card = service.resultPanel, card.isVisible else { throw UserFacingError("Smoke: missing long screenshot result card") }
        card.performPrimary()
        guard service.resultPanel == nil, service.pins.count == 1, service.pins.first?.image.png == board.data(forType: .png) else {
            throw UserFacingError("Smoke: long result card did not pin the saved image")
        }
        service.pins.first?.close()
        print("PASS: long screenshot result card pins the full stitched PNG, dismisses once and keeps the main panel closed")
        guard !opened, service.document === document, let data = board.data(forType: .png),
              let url = service.recent.first(where: { $0.lastPathComponent.hasPrefix("Long-") }),
              try Data(contentsOf: url) == data, let rep = NSBitmapImageRep(data: data), rep.pixelsHigh == 370,
              let pixel = rep.colorAt(x: 140, y: 275)?.usingColorSpace(.deviceRGB), pixel.redComponent < 0.01,
              pixel.blueComponent < 0.01, pixel.greenComponent < 0.01 else { throw UserFacingError("Smoke: saved/clipboard long PNG lost its mask or opened the main window") }
        print("PASS: annotate the assembled image, resume, undo/redo across growth, commit inline text and copy the exact saved native PNG without opening the main panel")

        let footer = Annotation(tool: .redact, points: [.init(x: 10, y: 2), .init(x: 50, y: 11)], color: .black, width: 2)
        let anchored = AnnotationDocument(image: NSImage(cgImage: image(offset: 0), size: .zero))
        anchored.marks = [first, footer]
        anchored.updateScrollingImage(document.image!, insertions: [(130, 12)])
        guard anchored.marks[0].bounds.minY == 310, anchored.marks[1] == footer else {
            throw UserFacingError("Smoke: growing the image displaced a fixed footer annotation")
        }

        let delayed = Feed(); delayed.delay = 0.1
        var cancellations = 0
        let pending = ScrollingCaptureController(frameProvider: { _, _ in delayed.read() })
        pending.prepareSyntheticCheck(autoStart: true) { if $0 == nil { cancellations += 1 } }
        defer { pending.cancel() }
        try wait { pending.started && !pending.processing }
        delayed.set(image(offset: 65))
        try wait { pending.processing }
        pending.annotate()
        try wait { pending.editorWindow != nil }
        guard pending.count == 2 else { throw UserFacingError("Smoke: annotation lost an in-flight scrolled frame") }
        pending.resumeCapture()
        delayed.set(image(offset: 130))
        try wait { pending.processing }
        pending.annotate(); pending.cancel()
        guard cancellations == 1, pending.editorWindow == nil else { throw UserFacingError("Smoke: cancelled annotation request retained an editor") }
        print("PASS: manual capture pauses after the pending frame, resumes and allows cancellation while preparing annotations")
    }

    static func runLiveFixture(model: AppModel) throws {
        let fixtures = NSRunningApplication.runningApplications(withBundleIdentifier: "app.itools.scrollfixturedebug")
        guard ProcessInfo.processInfo.arguments.contains("--smoke-test"), fixtures.count == 1,
              let fixture = fixtures.first, let display = NSScreen.screens.first?.captureGeometry else {
            throw UserFacingError("Smoke: synthetic scroll fixture is unavailable")
        }
        fixture.unhide()
        fixture.activate(options: [.activateIgnoringOtherApps])
        let activationDeadline = Date().addingTimeInterval(2)
        var windows = ScrollingCaptureController.visibleTargetWindows()
        while Date() < activationDeadline {
            if let target = windows.filter({ $0.pid == fixture.processIdentifier }).max(by: { $0.bounds.width*$0.bounds.height < $1.bounds.width*$1.bounds.height }),
               ScrollingCaptureController.targetPID(at: CGPoint(x: target.bounds.midX, y: target.bounds.midY), windows: windows) == fixture.processIdentifier { break }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            windows = ScrollingCaptureController.visibleTargetWindows()
        }
        guard let target = windows.filter({ $0.pid == fixture.processIdentifier }).max(by: { $0.bounds.width*$0.bounds.height < $1.bounds.width*$1.bounds.height }) else {
            throw UserFacingError("Smoke: synthetic fixture has no visible window")
        }
        if ProcessInfo.processInfo.arguments.contains("--recording-fixture-only") {
            let center = CGPoint(x: target.bounds.midX, y: display.frame.maxY - target.bounds.midY)
            guard let screen = NSScreen.screens.compactMap(\.captureGeometry).first(where: { $0.frame.contains(center) }) else {
                throw UserFacingError("Smoke: recording fixture is outside the available displays")
            }
            try RecordingSmokeChecks.runLive(display: screen, fixture: target, primaryTop: display.frame.maxY,
                                              destination: FileManager.default.temporaryDirectory)
            return
        }
        let bounds = target.bounds.insetBy(dx: 80, dy: 80)
        guard let targetIndex = windows.firstIndex(where: { $0.pid == fixture.processIdentifier && $0.bounds == target.bounds }),
              !windows[..<targetIndex].contains(where: { $0.pid != fixture.processIdentifier && $0.bounds.intersects(bounds) }) else {
            throw UserFacingError("Smoke: synthetic fixture is partially obscured")
        }
        guard ScrollingCaptureController.targetPID(at: CGPoint(x: bounds.midX, y: bounds.midY), windows: windows) == fixture.processIdentifier else {
            let owner = ScrollingCaptureController.targetPID(at: CGPoint(x: bounds.midX, y: bounds.midY), windows: windows)
            let identifier = owner.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier } ?? "unknown"
            throw UserFacingError("Smoke: synthetic fixture is obscured at the selected center; owner=\(identifier), fixture=\(fixture.processIdentifier), frame=\(target.bounds)")
        }
        let global = CGRect(x: bounds.minX, y: display.frame.maxY-bounds.maxY, width: bounds.width, height: bounds.height)
        guard let selectedDisplay = NSScreen.screens.compactMap(\.captureGeometry).first(where: { $0.frame.contains(global) }),
              let pixels = selectedDisplay.localPixels(from: global.offsetBy(dx: -selectedDisplay.frame.minX, dy: -selectedDisplay.frame.minY)) else {
            throw UserFacingError("Smoke: synthetic fixture does not fit on a display")
        }
        let controller = ScrollingCaptureController()
        defer { controller.cancel() }
        var releasedWithMask = false
        var result: ScrollingCaptureController.Output?
        controller.selectExisting(displayID: selectedDisplay.id, pixels: pixels,
                                  preferredTarget: target, releaseSelection: { releasedWithMask = controller.hasVisibleCaptureMask }) { result = $0 }
        try wait { controller.started }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        guard releasedWithMask, controller.count == 1, !controller.paused, controller.hasVisibleCaptureMask else {
            throw UserFacingError("Smoke: the stationary fixture should remain active with one frame and a visible mask")
        }
        scrollFixture(pid: fixture.processIdentifier)
        try wait { controller.count > 1 }
        print("PASS: live mask appears before selection release; capture waits for a manual scroll inside the test fixture before adding a frame")
        let blocker = NSWindow(contentRect: NSRect(x: global.midX - 36, y: global.midY - 18, width: 72, height: 36),
                               styleMask: .borderless, backing: .buffered, defer: false)
        blocker.isReleasedWhenClosed = false; blocker.level = .floating; blocker.hasShadow = false
        blocker.backgroundColor = .red
        defer { blocker.close() }
        blocker.orderFrontRegardless()
        try wait { controller.paused && !controller.processing }
        let confirmed = controller.height
        blocker.setFrameOrigin(CGPoint(x: global.maxX - 72, y: global.minY))
        scrollFixture(pid: fixture.processIdentifier)
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        guard controller.paused, controller.height == confirmed else {
            throw UserFacingError("Smoke: a corner obstruction was stitched into the new rows")
        }
        blocker.orderOut(nil)
        try wait { !controller.paused && controller.height > confirmed && !controller.processing }
        let lastHeight = controller.height
        controller.togglePause()
        blocker.orderFrontRegardless()
        scrollFixture(pid: fixture.processIdentifier)
        controller.finish()
        try wait { controller.reviewingPartial || result != nil }
        guard result == nil, controller.reviewingPartial, controller.message.contains("遮挡") else {
            throw UserFacingError("Smoke: paused completion did not check for an obstructed final frame")
        }
        controller.exportConfirmedPart()
        guard let image = result?.document.image, image.size.height == CGFloat(lastHeight),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = ScrollingCaptureController.frame(cg)?.rgba,
              !stride(from: 0, to: pixels.count, by: 4).contains(where: { pixels[$0] > 240 && pixels[$0+1] < 20 && pixels[$0+2] < 20 }) else {
            throw UserFacingError("Smoke: partial output included test-window red pixels or unconfirmed rows")
        }
        blocker.orderOut(nil)
        print("PASS: live centre and corner obstruction paused, recovered, paused finish excluded red window pixels")
        controller.cancel()
        var failures: [String] = []
        do { try checkFastRegionCapture(model: model, display: selectedDisplay, fixtureRect: global) }
        catch { failures.append(error.localizedDescription) }
        do { try CaptureInteractionLiveChecks.run(model: model, display: selectedDisplay, fixture: target, primaryTop: display.frame.maxY) }
        catch { failures.append(error.localizedDescription) }
        do {
            try RecordingSmokeChecks.runLive(display: selectedDisplay, fixture: target, primaryTop: display.frame.maxY,
                                              destination: FileManager.default.temporaryDirectory)
        } catch { failures.append(error.localizedDescription) }
        if !failures.isEmpty { throw UserFacingError(failures.joined(separator: "\n")) }
    }

    static func scrollFixture(pid: pid_t) {
        DistributedNotificationCenter.default().postNotificationName(
            .init("app.itools.scrollfixturedebug.scroll"), object: String(pid), userInfo: nil, deliverImmediately: true)
    }

    private static func checkFastRegionCapture(model: AppModel, display: CaptureDisplayGeometry, fixtureRect: CGRect) throws {
        guard model.captureEnabled else { throw UserFacingError("Smoke: screenshot module must be enabled for live fixture check") }
        let center = CGPoint(x: fixtureRect.midX, y: fixtureRect.midY)
        let canary = NSWindow(contentRect: CGRect(x: center.x-80, y: center.y-80, width: 160, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        canary.isReleasedWhenClosed = false; canary.level = .floating
        canary.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        canary.orderFrontRegardless(); canary.display()
        defer { model.capture.cancelRegionCapture(); canary.close() }
        let renderDeadline = Date().addingTimeInterval(2)
        func isRed(_ color: NSColor) -> Bool {
            color.redComponent > 0.8 && color.redComponent - max(color.greenComponent, color.blueComponent) > 0.55
        }
        var rendered = false, state = "no image"
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(canary.windowNumber), [.bestResolution]),
               let color = NSBitmapImageRep(cgImage: image).colorAt(x: image.width/2, y: image.height/2)?.usingColorSpace(.sRGB) {
                state = "\(image.width) × \(image.height) \(color)"
                rendered = isRed(color)
            }
        } while !rendered && Date() < renderDeadline
        guard rendered else {
            throw UserFacingError("Smoke: screenshot canary window was not rendered (visible=\(canary.isVisible), \(state))")
        }
        let quick = QuickPanelController(model: model)
        guard !quick.isShown else { throw UserFacingError("Smoke: quick panel should be closed") }
        let previousQuickAction = model.performQuickAction
        defer { model.performQuickAction = previousQuickAction }
        model.performQuickAction = { quick.perform($0) }
        model.performCommand("quick.screenshot")
        guard model.capture.busy, let region = RegionCaptureController.active else {
            throw UserFacingError("Smoke: closed-panel screenshot did not start immediately")
        }
        let deadline = Date().addingTimeInterval(4)
        while region.windows.isEmpty && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard let view = region.windows.compactMap({ $0.contentView as? RegionCaptureWorkspace }).first(where: { $0.display.id == display.id }) else {
            throw UserFacingError("Smoke: screenshot overlay did not appear on fixture display")
        }
        let x = Int((center.x-display.frame.minX) * display.scale)
        let y = Int((display.frame.maxY-center.y) * display.scale)
        guard let color = NSBitmapImageRep(cgImage: view.snapshot).colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
              !isRed(color) else {
            throw UserFacingError("Smoke: screenshot retained the hidden iTools canary window")
        }
        print("PASS: screenshot starts synchronously when quick panel is closed; real frozen image excludes the hidden app window")
    }

    private static func checkNativeLayout(destination: URL) throws {
        let page = NSImage(size: NSSize(width: 1000, height: 6000))
        page.lockFocus()
        NSColor.white.setFill(); CGRect(x: 0, y: 0, width: 1000, height: 6000).fill()
        for section in 0..<30 {
            let y = CGFloat(6000 - 120 - (section+1)*190)
            NSColor(calibratedWhite: 0.96, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 280, y: y, width: 680, height: 172), xRadius: 10, yRadius: 10).fill()
            ("Section \(section+1) / unique value \(section*137+41)" as NSString).draw(at: CGPoint(x: 306, y: y+116), withAttributes: [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.systemBlue])
            ("Continuous content with a fixed navigation sidebar." as NSString).draw(at: CGPoint(x: 306, y: y+70), withAttributes: [.font: NSFont.systemFont(ofSize: 19), .foregroundColor: NSColor.black])
            ("原生字体页面 · 完整保留后续滚动内容 · checksum \(section*section+29)" as NSString).draw(at: CGPoint(x: 306, y: y+30), withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.darkGray])
        }
        page.unlockFocus()
        let pageCG = page.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let fixed = NSImage(size: NSSize(width: 1000, height: 700))
        fixed.lockFocus()
        NSColor.white.setFill(); CGRect(x: 0, y: 0, width: 1000, height: 700).fill()
        NSColor(calibratedWhite: 0.94, alpha: 1).setFill(); CGRect(x: 0, y: 632, width: 1000, height: 68).fill()
        ("Fixed header · Settings" as NSString).draw(at: CGPoint(x: 26, y: 653), withAttributes: [.font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: NSColor.black])
        for item in 0..<11 {
            ("Navigation \(item+1)" as NSString).draw(at: CGPoint(x: 22, y: CGFloat(580-item*48)), withAttributes: [.font: NSFont.systemFont(ofSize: 19), .foregroundColor: NSColor.darkGray])
        }
        fixed.unlockFocus()
        let chrome = ScrollingCaptureController.frame(fixed.cgImage(forProposedRect: nil, context: nil, hints: nil)!)!
        let scale = pageCG.width / 1000, viewportHeight = chrome.height, sidebar = 250 * scale, header = 68 * scale
        let maximum = pageCG.height - viewportHeight
        var offsets = Array(stride(from: 0, through: maximum, by: 200 * scale))
        if offsets.last != maximum { offsets.append(maximum) }
        let stitcher = ScrollingStitcher()
        for offset in offsets {
            let slice = ScrollingCaptureController.frame(pageCG.cropping(to: CGRect(x: 0, y: offset, width: pageCG.width, height: viewportHeight))!)!
            var rgba = slice.rgba
            for y in 0..<viewportHeight {
                let start = y * pageCG.width * 4, length = (y < header ? pageCG.width : sidebar) * 4
                rgba.replaceSubrange(start..<start+length, with: chrome.rgba[start..<start+length])
            }
            guard case .added = stitcher.append(ScrollFrame(width: pageCG.width, height: viewportHeight, rgba: rgba)) else {
                throw UserFacingError("Smoke: native fixed-sidebar layout rejected scroll offset \(offset)")
            }
        }
        let original = ScrollingCaptureController.frame(pageCG)!, output = stitcher.output!
        guard output.height == pageCG.height else { throw UserFacingError("Smoke: fixed-sidebar long image stayed at first viewport") }
        for y in stride(from: header, to: output.height, by: 7) {
            let start = (y * output.width + sidebar) * 4, end = (y * output.width + output.width) * 4
            guard output.rgba[start..<end] == original.rgba[start..<end] else {
                throw UserFacingError("Smoke: native scrolling content has missing/repeated pixels at row \(y)")
            }
        }
        let longImage = ScrollingCaptureController.image(output)!
        try longImage.png!.write(to: destination.appendingPathComponent("fixed-sidebar-native-long.png"))
        let document = AnnotationDocument(image: longImage)
        let factor = CGFloat(scale)
        document.lineWidth = 3 * factor
        document.add(Annotation(tool: .rectangle, points: [CGPoint(x: 295 * factor, y: 5798 * factor), CGPoint(x: 626 * factor, y: 5841 * factor)],
                                color: .systemRed, width: document.lineWidth))
        document.add(Annotation(tool: .arrow, points: [CGPoint(x: 770 * factor, y: 5870 * factor), CGPoint(x: 646 * factor, y: 5822 * factor)],
                                color: .systemRed, width: document.lineWidth))
        document.select(nil)
        let frame = CGRect(x: 0, y: 0, width: 1060, height: 740)
        let window = SelectionWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let workspace = ScrollingAnnotationWorkspace(frame: frame, document: document, pixelScale: CGFloat(scale),
                                                     mode: .capture(frames: stitcher.count, disposition: .saveAndCopy, resume: {}, pin: { _ in }), complete: {}, cancel: {})
        window.contentView = workspace
        workspace.layoutSubtreeIfNeeded()
        let clip = workspace.scrollView.contentView
        guard clip.bounds.minY == 0, workspace.canvas.bounds.height > clip.bounds.height else { throw UserFacingError("Smoke: the latest rows aren't visible on entry") }
        clip.scroll(to: CGPoint(x: 0, y: workspace.canvas.bounds.height - clip.bounds.height))
        workspace.scrollView.reflectScrolledClipView(clip)
        guard abs(workspace.canvas.visibleRect.maxY - workspace.canvas.bounds.maxY) < 1 else { throw UserFacingError("Smoke: cannot review earlier rows") }
        guard let rep = workspace.bitmapImageRepForCachingDisplay(in: frame) else { throw UserFacingError("Smoke: long editor preview failed") }
        workspace.cacheDisplay(in: frame, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent("long-editor.png"))
        print("PASS: native typography with fixed sidebar/header stitches \(stitcher.count) viewports into \(output.height) px; moving content matches original document pixels")
    }
}
