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
        let visible = CGRect(x: -1300, y: 60, width: 1300, height: 740)
        let size = CGSize(width: 242, height: 48)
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
        print("PASS: synthetic MOV opens in timeline, both handles seek, selected interval exports as playable MP4 and the original is unchanged")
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
        let size = CGSize(width: 422, height: 126)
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
        timeline.mouseDown(with: mouse(.leftMouseDown, 0))
        timeline.mouseDragged(with: mouse(.leftMouseDragged, 0.25))
        timeline.mouseDown(with: mouse(.leftMouseDown, 1))
        timeline.mouseDragged(with: mouse(.leftMouseDragged, 0.75))
        guard abs(timeline.lower - timeline.duration * 0.25) < 0.01, abs(timeline.upper - timeline.duration * 0.75) < 0.01 else {
            throw UserFacingError("Smoke: trim handles didn't select the middle half")
        }
        let copy = destination.appendingPathComponent("trim-\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: copy) }
        editor.onExport = { asset, range in service.export(asset, range: range, to: copy) }
        editor.preview(); editor.export()
        try wait("trim export") { !service.converting }
        let asset = AVURLAsset(url: copy)
        guard service.latest == copy, try Data(contentsOf: source) == original,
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
    }
}
