import AppKit
import AVFoundation
import IToolsCore

enum RecordingSmokeChecks {
    private static func wait(_ stage: String, until ready: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(12)
        while !ready() {
            guard Date() < deadline else { throw UserFacingError("Smoke: recording timeout at \(stage)") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    static func run(destination: URL) throws {
        try verifyInputPreview(destination: destination)
        try verifyDisplayChoices(destination: destination)
        try RecordingTargetStripSmokeChecks.run()
        try verifyRecordingPanel()
        let visible = CGRect(x: -1300, y: 60, width: 1300, height: 740)
        let size = RecordingControls.barSize
        for area in [CGRect(x: -1100, y: 120, width: 930, height: 515),
                     CGRect(x: -1300, y: 60, width: 950, height: 740)] {
            guard let bar = RecordingControls.barFrame(around: area, visible: visible, size: size),
                  visible.contains(bar), !area.intersects(bar) else {
                throw UserFacingError("Smoke: mini controls overlap recording region or leave display")
            }
        }
        guard RecordingControls.barFrame(around: visible, visible: visible, size: size) == nil else {
            throw UserFacingError("Smoke: screen-filling recording did not fall back to menu bar")
        }
        print("PASS: recording controls avoid the selected region, respect secondary displays and fall back to the menu bar")
        let url = destination.appendingPathComponent("synthetic-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96
        ])
        let source = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 96
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? UserFacingError("Smoke: cannot write video fixture") }
        writer.startSession(atSourceTime: .zero)
        for index in 0..<30 {
            try wait("video fixture") { input.isReadyForMoreMediaData || writer.status == .failed }
            var buffer: CVPixelBuffer?
            guard let pool = source.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw UserFacingError("Smoke: cannot create video frame")
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(20 + index * 7), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard source.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 15)) else {
                throw writer.error ?? UserFacingError("Smoke: cannot append video frame")
            }
        }
        input.markAsFinished(); writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1)); writer.finishWriting {}
        try wait("fixture finalization") { writer.status == .completed || writer.status == .failed }
        if let error = writer.error { throw error }
        try verifyCompletion(source: url, destination: destination)
        let service = RecordingService()
        service.showTrim(url)
        try exerciseTrim(service, source: url, destination: destination)
        print("PASS: both trim handles, independent playhead, frame stepping, I/O, reset and playable MP4 copy preserve the original")
    }

    private static func verifyRecordingPanel() throws {
        let model = AppModel()
        let panel = RecordingPanelController(model: model)
        let quick = QuickPanelController(model: model)
        var openedMain = false
        model.showWindow = { openedMain = true }
        model.performQuickAction = { quick.perform($0) }
        model.toggleRecordingPanel = { panel.toggle() }
        defer { panel.close() }
        guard AppCommands.catalog.first(where: { $0.id == "quick.recording" })?.initial == KeyChord(15, 12) else {
            throw UserFacingError("Smoke: independent recording shortcut missing")
        }
        if model.recordingEnabled {
            model.performCommand("quick.recording")
            guard panel.panel.isVisible, panel.panel.styleMask.contains(.nonactivatingPanel),
                  !openedMain, model.page == .overview, !model.recorder.isActive else {
                throw UserFacingError("Smoke: recording shortcut opened the workspace or started recording")
            }
            model.performCommand("quick.recording")
            guard !panel.panel.isVisible else { throw UserFacingError("Smoke: recording panel did not toggle off") }
        }
        model.performCommand(ToolPage.recording.shortcutID)
        guard openedMain, model.page == .recording else { throw UserFacingError("Smoke: recording page shortcut lost") }
        print("PASS: independent recording panel shortcut and main recording page have separate actions")
    }

    private static func verifyDisplayChoices(destination: URL) throws {
        let service = RecordingService(), choices = RecordingTarget.displays()
        let movie = destination.appendingPathComponent("cancelled-\(UUID()).mov")
        guard !choices.isEmpty, choices.map(\.displayID) == NSScreen.screens.compactMap({ $0.captureGeometry?.id }) else {
            throw UserFacingError("Smoke: recording choices don't match connected displays")
        }
        defer { service.stop() }
        for choice in choices {
            for seconds in [5, 0] {
                service.countdownSeconds = seconds
                service.prepare(destination: movie, audioOnly: false, region: nil, displayID: choice.displayID)
                guard service.controls.panel?.screen?.captureGeometry?.id == choice.displayID, service.mode == .display else {
                    throw UserFacingError("Smoke: recording prepared on the wrong display")
                }
                service.controls.advance()
                let countdown = service.controls.remaining
                service.stop()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                guard countdown == (seconds == 0 ? nil : seconds), service.state == .idle,
                      service.controls.panel == nil, !FileManager.default.fileExists(atPath: movie.path) else {
                    throw UserFacingError("Smoke: cancelled preparation started a recording")
                }
            }
        }
        print("PASS: all \(choices.count) display choices target the correct screen, 5-second and instant starts cancel before capture")
    }

    private static func verifyCompletion(source: URL, destination: URL) throws {
        let fm = FileManager.default
        let root = destination.appendingPathComponent("recording-results-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let output = root.appendingPathComponent("output.mov")
        let temp = root.appendingPathComponent(".itools-recording-test.mov")
        let error = UserFacingError("模拟录制中断")
        let original = try Data(contentsOf: source)
        try original.write(to: temp)
        guard case .saved(let url) = RecordingService.finish(temp, destination: output, error: nil),
              url == output, try Data(contentsOf: url) == original else {
            throw UserFacingError("Smoke: valid recording did not save")
        }
        guard case .failed = RecordingService.finish(temp, destination: output, error: error) else {
            throw UserFacingError("Smoke: missing recording claimed a saved file")
        }
        try original.write(to: temp)
        let retained = RecordingService.finish(temp, destination: root.appendingPathComponent("missing/output.mov"), error: nil)
        guard case .retained(let kept, .moveFailed, true, _) = retained, kept == temp,
              case .retained(_, .interrupted, true, _) = RecordingService.finish(temp, destination: output, error: error),
              (try? retained.copyRetained(to: temp)) == nil else {
            throw UserFacingError("Smoke: wrong recovery state or overwrite of original")
        }
        let recovered = root.appendingPathComponent("recovered.mov")
        try retained.copyRetained(to: recovered)
        guard try Data(contentsOf: recovered) == original, try Data(contentsOf: temp) == original else {
            throw UserFacingError("Smoke: recovery changed the original recording")
        }
        let broken = Data("partial".utf8)
        try broken.write(to: temp)
        let service = RecordingService()
        let presenter = NoticeCenter.shared.errorPresenter
        defer { NoticeCenter.shared.errorPresenter = presenter }
        var notice: String?
        NoticeCenter.shared.errorPresenter = { notice = $0 }
        service.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: temp, from: [], error: error)
        try wait("failed recording") { notice != nil }
        guard case .retained(_, .interrupted, false, _) = service.outcome, service.latest == nil,
              service.resultPanel == nil, service.state == .idle,
              try Data(contentsOf: temp) == broken, try Data(contentsOf: output) == original else {
            throw UserFacingError("Smoke: unplayable recording presented as saved or changed the original")
        }
        print("PASS: recording save, failed move, playable recovery, unplayable partial file and missing file stay distinct")
    }

    private static func verifyInputPreview(destination: URL) throws {
        let service = RecordingService(), audio = service.audioPreview
        let mic = RecordingAudioPreview.Source(id: "local", name: "Mac 内置麦克风")
        let loop = RecordingAudioPreview.Source(id: "loop", name: "虚拟音频输入 2ch")
        let inputs = [mic, loop]
        let auth = AVCaptureDevice.authorizationStatus(for: .audio)
        audio.select(enabled: false, id: "", sources: inputs, defaultInput: mic, authorization: .authorized)
        guard audio.level.state == .off else { throw UserFacingError("Smoke: muted preparation monitored audio") }
        audio.select(enabled: true, id: "", sources: inputs, defaultInput: mic, authorization: .notDetermined)
        guard audio.source?.name == mic.name, audio.level.state == .needsPermission else {
            throw UserFacingError("Smoke: default audio input or permission not represented")
        }
        audio.select(enabled: true, id: loop.id, sources: inputs, defaultInput: mic, authorization: .authorized)
        guard audio.source?.id == loop.id, audio.level.state == .listening else {
            throw UserFacingError("Smoke: selected virtual input did not override default")
        }
        service.microphone = true
        let panel = RecordingSetup(service: service, controls: service.controls, audio: audio)
        let size = RecordingControls.setupSize
        audio.read(-30, now: 1)
        guard audio.level.value == 0.5 else { throw UserFacingError("Smoke: audio meter did not respond to power") }
        try ShortcutSmokeChecks.export(panel, size: size, name: "recording-audio-setup", destination: destination)
        audio.read(-.infinity, now: 3.1)
        guard audio.level.state == .quiet, audio.level.value == 0 else { throw UserFacingError("Smoke: prolonged silence not shown") }
        try ShortcutSmokeChecks.export(panel, size: size, name: "recording-audio-quiet", destination: destination)
        audio.read(-8, now: 3.2)
        guard audio.level.state == .listening, audio.level.value > 0.8 else { throw UserFacingError("Smoke: signal did not clear silence") }
        audio.select(enabled: true, id: loop.id, sources: [mic], defaultInput: mic, authorization: .authorized)
        guard audio.source == nil, audio.level.state == .disconnected,
              AVCaptureDevice.authorizationStatus(for: .audio) == auth else {
            throw UserFacingError("Smoke: unplugging virtual input switched microphones or changed authorization")
        }
        try ShortcutSmokeChecks.export(panel, size: size, name: "recording-audio-disconnected", destination: destination)
        print("PASS: synthetic recording setup shows default and virtual input, handles silence, recovery and disconnect without opening the microphone")
    }

    private static func exerciseTrim(_ service: RecordingService, source: URL, destination: URL) throws {
        guard let editor = service.trimPanel, editor.asset.url == source else {
            throw UserFacingError("Smoke: trim editor did not open the current recording")
        }
        defer { editor.close() }
        let original = try Data(contentsOf: source)
        let timeline = editor.timeline
        func mouse(_ type: NSEvent.EventType, _ fraction: Double) -> NSEvent {
            let point = timeline.convert(CGPoint(x: 6 + (timeline.bounds.width - 12) * fraction, y: 22), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                      windowNumber: editor.windowNumber, context: nil, eventNumber: 1,
                                      clickCount: 1, pressure: 1)!
        }
        func key(_ code: UInt16, _ text: String) {
            editor.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: editor.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code)!)
        }
        timeline.mouseDown(with: mouse(.leftMouseDown, 0.2)); key(34, "i")
        timeline.mouseDown(with: mouse(.leftMouseDown, 0.8)); key(31, "o")
        guard abs(timeline.lower - timeline.duration * 0.2) < 0.01, abs(timeline.upper - timeline.duration * 0.8) < 0.01 else {
            throw UserFacingError("Smoke: I/O did not mark the playhead")
        }
        editor.resetSelection()
        timeline.mouseDown(with: mouse(.leftMouseDown, 0))
        timeline.mouseDragged(with: mouse(.leftMouseDragged, 0.25))
        timeline.mouseDown(with: mouse(.leftMouseDown, 1))
        timeline.mouseDragged(with: mouse(.leftMouseDragged, 0.75))
        guard abs(timeline.lower - timeline.duration * 0.25) < 0.01, abs(timeline.upper - timeline.duration * 0.75) < 0.01 else {
            throw UserFacingError("Smoke: trim handles didn't select the middle half")
        }
        let selection = timeline.lower...timeline.upper
        timeline.mouseDown(with: mouse(.leftMouseDown, 0.4))
        timeline.mouseDragged(with: mouse(.leftMouseDragged, 0.5))
        let middle = timeline.playhead
        key(123, "\u{f702}")
        let previous = timeline.playhead
        key(124, "\u{f703}")
        guard abs(middle - timeline.duration / 2) < 0.01, previous < middle,
              timeline.playhead > previous, selection == (timeline.lower...timeline.upper) else {
            throw UserFacingError("Smoke: seeking or keyboard stepping moved the trim range")
        }
        let copy = destination.appendingPathComponent("trim-\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: copy) }
        editor.onExport = { [weak editor] asset, range in service.export(asset, range: range, to: copy, editor: editor) }
        editor.export()
        guard service.converting else { throw UserFacingError("Smoke: export did not start") }
        editor.cancelExport()
        try wait("cancelled trim") { !service.converting }
        guard !FileManager.default.fileExists(atPath: copy.path), editor.isVisible,
              selection == (timeline.lower...timeline.upper), try Data(contentsOf: source) == original else {
            throw UserFacingError("Smoke: cancelled export changed the source, lost the selection or wrote a file")
        }
        editor.preview(); editor.export()
        try wait("trim export") { !service.converting && service.resultPanel != nil }
        service.resultPanel?.close()
        let asset = AVURLAsset(url: copy)
        guard !editor.isVisible, service.latest == copy, try Data(contentsOf: source) == original,
              abs(asset.duration.seconds - timeline.duration * 0.5) < 0.15 else {
            throw UserFacingError("Smoke: wrong trim duration or original file changed")
        }
        _ = try AVAssetImageGenerator(asset: asset).copyCGImage(at: .zero, actualTime: nil)
    }

    static func runLive(display: CaptureDisplayGeometry, fixture: ScrollingCaptureController.CaptureWindowTarget,
                        primaryTop: CGFloat, destination: URL) throws {
        let region = CGRect(x: fixture.bounds.midX - 160, y: fixture.bounds.midY - 96, width: 320, height: 192)
        let global = CGRect(x: region.minX, y: primaryTop - region.maxY, width: region.width, height: region.height)
        guard ProcessInfo.processInfo.arguments.contains("--scroll-fixture-check"),
              NSRunningApplication(processIdentifier: fixture.pid)?.bundleIdentifier == "app.itools.scrollfixturedebug",
              fixture.bounds.contains(region), display.frame.contains(global), CGPreflightScreenCaptureAccess(),
              let pixels = display.localPixels(from: global.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)) else {
            throw UserFacingError("Smoke: cannot isolate the synthetic recording region")
        }
        func checkFixture() throws {
            let windows = ScrollingCaptureController.visibleTargetWindows()
            guard let index = windows.firstIndex(where: { $0.pid == fixture.pid && $0.bounds == fixture.bounds }),
                  !windows[..<index].contains(where: { $0.pid != fixture.pid && $0.bounds.intersects(region) }) else {
                throw UserFacingError("Smoke: synthetic recording fixture is obscured")
            }
        }
        try checkFixture()
        let service = RecordingService()
        let movie = destination.appendingPathComponent("recording-fixture-\(UUID()).mov")
        service.showCursor = false
        defer {
            service.stop(); service.resultPanel?.close(); service.trimPanel?.close()
            try? FileManager.default.removeItem(at: movie)
        }
        service.prepare(destination: movie, audioOnly: false, region: pixels, displayID: display.id)
        service.controls.advance()
        guard service.controls.remaining == 3 else { throw UserFacingError("Smoke: countdown missing") }
        service.stop()
        guard service.state == .idle, service.controls.panel == nil, !FileManager.default.fileExists(atPath: movie.path) else {
            throw UserFacingError("Smoke: cancelled countdown started recording")
        }
        service.prepare(destination: movie, audioOnly: false, region: pixels, displayID: display.id)
        service.controls.advance()
        try checkFixture()
        service.controls.advance()
        try wait("real capture start") { service.state == .recording || service.state == .idle }
        guard service.state == .recording, let bar = service.controls.panel, !bar.frame.intersects(global),
              !service.microphone else { throw UserFacingError("Smoke: recording mini controls missing, misplaced or mic enabled") }
        ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
        RunLoop.main.run(until: Date().addingTimeInterval(0.85))
        service.pauseResume()
        let paused = service.elapsed
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        guard service.state == .paused, paused == service.elapsed else { throw UserFacingError("Smoke: recording did not pause") }
        service.pauseResume()
        ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
        RunLoop.main.run(until: Date().addingTimeInterval(0.9))
        service.stop()
        try wait("real recording result") { service.state == .idle && service.resultPanel != nil }
        let asset = AVURLAsset(url: movie)
        guard service.latest == movie, !bar.isVisible, asset.duration.seconds > 0.6,
              asset.tracks(withMediaType: .audio).isEmpty,
              let size = asset.tracks(withMediaType: .video).first?.naturalSize,
              size == pixels.size || size == region.size else { throw UserFacingError("Smoke: missing or incorrectly cropped silent recording") }
        service.resultPanel?.performPrimary()
        try exerciseTrim(service, source: movie, destination: destination)
        print("PASS: countdown cancelled, skipped, fixture-only recording \(Int(size.width))×\(Int(size.height)), pause/resume, save, result card and trim export")
        if #available(macOS 12.3, *) { try verifyWindow(fixture: fixture, destination: destination) }
    }

    private static func verifyWindow(fixture: ScrollingCaptureController.CaptureWindowTarget, destination: URL) throws {
        var windows: Result<[RecordingWindowSource], Error>?
        Task { @MainActor in
            do { windows = .success(try await RecordingWindowSource.available()) }
            catch { windows = .failure(error) }
        }
        try wait("recordable windows") { windows != nil }
        guard let source = try windows?.get().first(where: { $0.pid == fixture.pid && $0.id == fixture.id }),
              let choice = RecordingTarget.application(source) else { throw UserFacingError("Smoke: fixture not in window choices") }
        let movie = destination.appendingPathComponent("window-\(UUID()).mov")
        let service = RecordingService()
        let cover = NSPanel(contentRect: source.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        cover.isReleasedWhenClosed = false; cover.backgroundColor = .magenta; cover.level = .floating
        let old = NoticeCenter.shared.errorPresenter
        var failure: String?
        NoticeCenter.shared.errorPresenter = { failure = $0 }
        defer {
            cover.close(); service.stop(); service.resultPanel?.close(); service.trimPanel?.close()
            NoticeCenter.shared.errorPresenter = old
            try? FileManager.default.removeItem(at: movie)
        }
        service.countdownSeconds = 0; service.showCursor = false
        service.prepare(destination: movie, audioOnly: false, region: nil, displayID: choice.displayID, window: source)
        service.controls.advance()
        try wait("isolated window start") { service.state == .recording || service.state == .idle }
        guard service.state == .recording, service.mode == .window, service.controls.panel?.isVisible == true else {
            throw UserFacingError("Smoke: window start failed " + (failure ?? service.state.rawValue))
        }
        cover.orderFrontRegardless()
        ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        service.pauseResume()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        service.pauseResume()
        ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        service.stop(); cover.orderOut(nil)
        try wait("isolated window save") { service.state == .idle }
        let asset = AVURLAsset(url: movie)
        guard service.latest == movie, (1.3...2.1).contains(asset.duration.seconds),
              asset.tracks(withMediaType: .audio).isEmpty else {
            throw UserFacingError("Smoke: window recording duration \(asset.duration.seconds) or save failed " + (failure ?? ""))
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 180, height: 180)
        let frame = try generator.copyCGImage(at: CMTime(seconds: 1, preferredTimescale: 600), actualTime: nil)
        let pixels = NSBitmapImageRep(cgImage: frame)
        guard let center = pixels.colorAt(x: frame.width / 2, y: frame.height / 2)?.usingColorSpace(.sRGB),
              center.greenComponent > 0.25 else { throw UserFacingError("Smoke: magenta occluder or empty image in window recording") }
        try wait("window result card") { service.resultPanel != nil }
        service.resultPanel?.performPrimary()
        try exerciseTrim(service, source: movie, destination: destination)
        print("PASS: isolated application window, occlusion, pause removed from \(asset.duration.seconds) s MOV, result card and MP4 trim")
    }
}
