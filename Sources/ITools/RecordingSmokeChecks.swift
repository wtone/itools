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
        try verifyAudioBoundary(destination)
        try verifyAudioControls()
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
        let control = destination.appendingPathComponent("pause-control-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: control) }
        try writeCards(to: url, includePausedFrame: false)
        try writeCards(to: control, includePausedFrame: true)
        let clean = try readCards(AVURLAsset(url: url))
        let leak = try readCards(AVURLAsset(url: control))
        guard clean.passed, clean.blue == 15, clean.green == 15,
              !leak.passed, leak.blue == 14, leak.red == 1, leak.green == 15 else {
            throw UserFacingError("Smoke: pause frame checker missed its control, clean \(clean), control \(leak)")
        }
        print("PASS: decoded all 30 H.264 frames per movie, clean \(clean), rejected single-frame leak \(leak)")
        let variable = destination.appendingPathComponent("variable-rate-\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: variable) }
        try writeCards(to: variable, includePausedFrame: false, variableRate: true)
        try verifyTrimSteps(url, times: clean.times, variableRate: false)
        try verifyTrimSteps(variable, times: readCards(AVURLAsset(url: variable)).times, variableRate: true)
        try verifyCompletion(source: url, destination: destination)
        try verifyGIFGuard(movie: url, destination: destination)
        let service = RecordingService()
        service.showTrim(url)
        try exerciseTrim(service, source: url, destination: destination)
        print("PASS: both trim handles, independent playhead, nominal time steps, I/O, reset and playable MP4 copy preserve the original")
    }

    private static func writeCards(to url: URL, includePausedFrame: Bool, variableRate: Bool = false) throws {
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
            guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
                throw UserFacingError("Smoke: cannot lock video fixture")
            }
            let bgra: UInt32 = includePausedFrame && index == 14 ? 0xFFFF0000 : index < 15 ? 0xFF0000FF : 0xFF00FF00
            CVPixelBufferGetBaseAddress(buffer)!.initializeMemory(as: UInt32.self, repeating: bgra,
                                                                  count: CVPixelBufferGetDataSize(buffer) / 4)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            // Alternate 1/60 and 3/60 second intervals for the variable-rate clip.
            let time = variableRate ? CMTime(value: Int64(2 * index - index % 2), timescale: 60)
                                    : CMTime(value: Int64(index), timescale: 15)
            guard source.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? UserFacingError("Smoke: cannot append video frame")
            }
        }
        input.markAsFinished(); writer.endSession(atSourceTime: CMTime(value: variableRate ? 1 : 2, timescale: 1)); writer.finishWriting {}
        try wait("fixture finalization") { writer.status == .completed || writer.status == .failed }
        if let error = writer.error { throw error }
    }

    private enum Card: String {
        case blue, red, green
        init?(red: Int, green: Int, blue: Int) {
            if red > 160 && red - max(blue, green) > 105 { self = .red }
            else if green > 160 && green - max(red, blue) > 105 { self = .green }
            else if blue > 160 && blue - max(red, green) > 105 { self = .blue }
            else { return nil }
        }
    }

    private struct CardCounts: CustomStringConvertible {
        var blue = 0, red = 0, green = 0
        var times: [Double] = []
        var passed: Bool { blue > 0 && red == 0 && green > 0 }
        var description: String { "A=\(blue), B=\(red), C=\(green)" }
    }

    private static func readCards(_ asset: AVAsset) throws -> CardCounts {
        guard let track = asset.tracks(withMediaType: .video).first else { throw UserFacingError("Smoke: missing color card video") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? UserFacingError("Smoke: cannot decode color cards") }
        var counts = CardCounts()
        while let sample = output.copyNextSampleBuffer() {
            counts.times.append(sample.presentationTimeStamp.seconds)
            guard let image = sample.imageBuffer, CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else {
                throw UserFacingError("Smoke: unreadable color card frame after \(counts)")
            }
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(image), CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferGetWidth(image) >= 8, CVPixelBufferGetHeight(image) >= 8 else {
                throw UserFacingError("Smoke: unexpected color card pixel format")
            }
            let centerX = CVPixelBufferGetWidth(image) / 2, centerY = CVPixelBufferGetHeight(image) / 2
            var red = 0, green = 0, blue = 0
            for y in centerY-4..<centerY+4 {
                let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(image)).assumingMemoryBound(to: UInt8.self)
                for x in centerX-4..<centerX+4 {
                    blue += Int(row[4*x]); green += Int(row[4*x+1]); red += Int(row[4*x+2])
                }
            }
            switch Card(red: red / 64, green: green / 64, blue: blue / 64) {
            case .blue: counts.blue += 1
            case .red: counts.red += 1
            case .green: counts.green += 1
            case nil: throw UserFacingError("Smoke: occluder or unknown color at \(sample.presentationTimeStamp.seconds) s, RGB \(red / 64), \(green / 64), \(blue / 64)")
            }
        }
        guard reader.status == .completed else { throw reader.error ?? UserFacingError("Smoke: incomplete frame check") }
        return counts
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
        let choice = try RecordingDestination(output)
        try original.write(to: temp)
        guard case .saved(let url) = RecordingService.finish(temp, destination: choice, error: nil),
              url == output, try Data(contentsOf: url) == original else {
            throw UserFacingError("Smoke: valid recording did not save")
        }
        guard case .failed = RecordingService.finish(temp, destination: choice, error: error) else {
            throw UserFacingError("Smoke: missing recording claimed a saved file")
        }
        try original.write(to: temp)
        let missing = try RecordingDestination(root.appendingPathComponent("missing/output.mov"))
        let retained = RecordingService.finish(temp, destination: missing, error: nil)
        guard case .retained(let kept, .moveFailed, true, _) = retained, kept == temp,
              case .retained(_, .interrupted, true, _) = RecordingService.finish(temp, destination: choice, error: error),
              (try? retained.copyRetained(to: temp)) == nil else {
            throw UserFacingError("Smoke: wrong recovery state or overwrite of original")
        }
        let recovered = root.appendingPathComponent("recovered.mov")
        try retained.copyRetained(to: recovered)
        guard try Data(contentsOf: recovered) == original, try Data(contentsOf: temp) == original else {
            throw UserFacingError("Smoke: recovery changed the original recording")
        }
        let audio = root.appendingPathComponent("synthetic.m4a")
        try writeAudio(to: audio)
        for fixture in [source, audio] { try verifyNameConflicts(fixture, in: root) }
        print("PASS: MOV and M4A preserve late arrivals, edits and recovery copies, and allow unchanged replacements")
        let presenter = NoticeCenter.shared.errorPresenter
        defer { NoticeCenter.shared.errorPresenter = presenter }
        var notice: String?
        NoticeCenter.shared.errorPresenter = { notice = $0 }
        let model = AppModel()
        var opened = 0
        model.showWindow = { opened += 1 }
        let service = model.recorder
        service.presentCompletion(.saved(audio), movie: false)
        guard opened == 0 else { throw UserFacingError("Smoke: successful save interrupted the user") }
        let conflict = RecordingService.finish(temp, destination: choice, error: nil)
        service.presentCompletion(conflict, movie: true)
        try wait("recording conflict") { notice != nil }
        guard opened == 1, model.page == .recording, service.latest == nil, service.resultPanel == nil,
              notice?.contains("另存副本") == true, case .retained(_, .destinationChanged, true, _) = service.outcome else {
            throw UserFacingError("Smoke: changed target did not reveal the recording recovery action")
        }
        print("PASS: conflicts request the recording workspace and explain recovery, normal saves stay in place")
        notice = nil
        let broken = Data("partial".utf8)
        try broken.write(to: temp)
        service.fileOutput(AVCaptureMovieFileOutput(), didFinishRecordingTo: temp, from: [], error: error)
        try wait("failed recording") { notice != nil }
        guard case .retained(_, .interrupted, false, _) = service.outcome, service.latest == nil,
              service.resultPanel == nil, service.state == .idle,
              try Data(contentsOf: temp) == broken, try Data(contentsOf: output) == original else {
            throw UserFacingError("Smoke: unplayable recording presented as saved or changed the original")
        }
        print("PASS: recording save, failed move, playable recovery, unplayable partial file and missing file stay distinct")
    }

    private static func verifyAudioControls() throws {
        let service = RecordingService()
        defer { service.stop() }
        let device = "模拟音频输入"
        service.mode = .audio
        service.state = .starting
        service.recordingStarted(audioDevice: device)
        try wait("audio-only timer") { service.elapsed >= 1 }
        guard service.controls.panel == nil, let status = service.controls.status,
              let button = status.button, let menu = status.menu,
              button.title == "● " + service.elapsedLabel, button.toolTip?.contains(device) == true,
              menu.items.first?.title == "仅录音 · " + device,
              !menu.items.contains(where: { $0.title.contains("fps") || $0.title.contains("画面") }),
              let toggle = menu.items.firstIndex(where: { $0.title.hasPrefix("暂停录制") }),
              let stop = menu.items.firstIndex(where: { $0.title.hasPrefix("停止并保存") }) else {
            throw UserFacingError("Smoke: audio-only menu missing timer, controls or input, or showing video settings")
        }
        menu.performActionForItem(at: toggle)
        guard service.state == .pausing, !menu.items[toggle].isEnabled, button.title.hasPrefix("正在暂停") else {
            throw UserFacingError("Smoke: audio-only pause indicated before confirmation")
        }
        service.confirmPause(true)
        try wait("audio-only pause") { service.state == .paused }
        let frozen = service.elapsed
        RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        guard service.elapsed == frozen, button.title == "Ⅱ " + service.elapsedLabel,
              menu.items[toggle].isEnabled, menu.items[toggle].title.hasPrefix("继续录制") else {
            throw UserFacingError("Smoke: paused audio-only timer advanced or resume unavailable")
        }
        menu.performActionForItem(at: toggle)
        guard service.state == .resuming, !menu.items[toggle].isEnabled, button.title.hasPrefix("正在继续") else {
            throw UserFacingError("Smoke: audio-only resume indicated before confirmation")
        }
        service.confirmPause(false)
        try wait("audio-only resume") { service.elapsed >= frozen + 1 }
        guard button.title == "● " + service.elapsedLabel, menu.items[toggle].isEnabled else {
            throw UserFacingError("Smoke: audio-only menu did not resume")
        }
        menu.performActionForItem(at: stop)
        guard service.state == .stopping, service.controls.status == nil else {
            throw UserFacingError("Smoke: stopped audio-only recording retained its menu timer")
        }
        print("PASS: simulated audio-only start without setup shows input and timer, waits for pause and resume, freezes and removes menu on stop")
    }

    private static func verifyAudioBoundary(_ root: URL) throws {
        let url = root.appendingPathComponent("resume-tone-\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let rate = 44100.0
        let resume = CMTime(value: 2, timescale: 1)
        var boundary = RecordingService.ResumeBoundary(time: resume, tracks: [kCMMediaType_Audio, kCMMediaType_Video])
        guard !boundary.accepts(kCMMediaType_Video, at: resume) else {
            throw UserFacingError("Smoke: resumed before audio caught up")
        }
        do {
            let writer = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1
            ])
            guard let block = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 22050),
                  let samples = block.floatChannelData?[0] else { throw UserFacingError("Smoke: no tone buffer") }
            block.frameLength = block.frameCapacity
            for (second, tone) in [440, 880, 1320].enumerated() {
                for i in 0..<Int(block.frameLength) {
                    samples[i] = Float(0.5 * sin(2 * Double.pi * Double(tone * i) / rate))
                }
                if second == 0 || boundary.accepts(kCMMediaType_Audio, at: CMTime(value: Int64(second), timescale: 1)) {
                    try writer.write(from: block)
                }
            }
        }
        let reader = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(reader.length)),
              let signal = buffer.floatChannelData?[0] else { throw UserFacingError("Smoke: cannot decode tones") }
        try reader.read(into: buffer)
        func amplitude(_ frequency: Double) -> Double {
            var x = 0.0, y = 0.0
            for i in 0..<Int(buffer.frameLength) {
                let phase = 2 * Double.pi * frequency * Double(i) / rate
                x += cos(phase) * Double(signal[i])
                y += sin(phase) * Double(signal[i])
            }
            return hypot(x, y) / rate
        }
        guard amplitude(440) > 0.08, amplitude(1320) > 0.08, amplitude(880) < 0.002 else {
            throw UserFacingError("Smoke: paused audio passed the resume boundary or adjacent tones were lost")
        }
        print("PASS: synthetic audio through resume boundary, decoded AAC kept 440/1320 Hz, rejected delayed 880 Hz, no live mic")
    }

    private static func writeAudio(to url: URL) throws {
        let audio = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
        ])
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 44100),
              let channel = buffer.floatChannelData?[0] else { throw UserFacingError("Smoke: cannot create audio fixture") }
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { channel[i] = sin(Float(i) * 0.02) * 0.01 }
        try audio.write(from: buffer)
    }

    private static func verifyNameConflicts(_ source: URL, in root: URL) throws {
        let ext = source.pathExtension
        let file = root.appendingPathComponent(".itools-recording-conflict.\(ext)")
        let target = root.appendingPathComponent("lecture.\(ext)")
        let bytes = try Data(contentsOf: source)
        try bytes.write(to: file)
        for edit in [false, true] {
            let choice = try RecordingDestination(target)
            let other = Data((edit ? "edit" : "late").utf8)
            try other.write(to: target)
            let result = RecordingService.finish(file, destination: choice, error: nil)
            let copy = root.appendingPathComponent("recovered-\(edit).\(ext)")
            guard case .retained(let kept, .destinationChanged, true, _) = result, kept == file else {
                throw UserFacingError("Smoke: changed destination not reported as recoverable")
            }
            try result.copyRetained(to: copy)
            guard try Data(contentsOf: target) == other, try Data(contentsOf: copy) == bytes,
                  try Data(contentsOf: file) == bytes else { throw UserFacingError("Smoke: lost recording or edited file") }
        }
        let unchanged = try RecordingDestination(target)
        guard case .saved(let saved) = RecordingService.finish(file, destination: unchanged, error: nil),
              saved == target, try Data(contentsOf: target) == bytes else {
            throw UserFacingError("Smoke: confirmed replacement did not save")
        }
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

    private static func verifyTrimSteps(_ url: URL, times: [Double], variableRate: Bool) throws {
        let editor = try RecordingTrimPanel(url: url)
        defer { editor.close() }
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
        guard times.count == 30, let shortest = gaps.min(), let longest = gaps.max(),
              shortest > 0, (longest - shortest > 0.001) == variableRate,
              let track = editor.asset.tracks(withMediaType: .video).first, track.nominalFrameRate > 0 else {
            throw UserFacingError("Smoke: trim fixture did not encode the expected frame intervals")
        }
        let buttons = editor.contentView?.subviews.compactMap { $0 as? NSButton }
            .filter { $0.toolTip?.contains("微调播放头") == true } ?? []
        guard buttons.count == 2, buttons.allSatisfy({ $0.accessibilityLabel() == $0.toolTip }) else {
            throw UserFacingError("Smoke: trim arrow buttons and accessibility labels disagree")
        }
        let step = 1 / Double(track.nominalFrameRate)
        for code: UInt16 in [124, 124, 123] {
            let before = editor.timeline.playhead
            let text = code == 124 ? "\u{f703}" : "\u{f702}"
            editor.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: editor.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code)!)
            let delta = editor.timeline.playhead - before
            guard abs(delta - (code == 124 ? step : -step)) < 0.000001 else {
                throw UserFacingError("Smoke: unexpected trim arrow step \(delta) at \(track.nominalFrameRate) fps")
            }
        }
        print("PASS: \(track.nominalFrameRate) fps trim arrows step \(step) s, decoded intervals \(shortest)...\(longest) s")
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

    private static func requestCard(_ card: Card?, pid: pid_t) {
        DistributedNotificationCenter.default().postNotificationName(
            .init("app.itools.scrollfixturedebug.card"), object: String(pid),
            userInfo: ["color": card?.rawValue ?? "none"], deliverImmediately: true)
    }

    private static func showCard(_ card: Card, on fixture: ScrollingCaptureController.CaptureWindowTarget) throws {
        requestCard(card, pid: fixture.pid)
        let center = CGRect(x: fixture.bounds.midX - 4, y: fixture.bounds.midY - 4, width: 8, height: 8)
        // Verify the fixture itself changed, even when the test cover obscures it on screen.
        var previous = ""
        try wait("rendering \(card.rawValue) fixture card") {
            guard let frame = CGWindowListCreateImage(center, .optionIncludingWindow, fixture.id, [.bestResolution]),
                  let pixel = NSBitmapImageRep(cgImage: frame).colorAt(x: frame.width / 2, y: frame.height / 2)?.usingColorSpace(.sRGB)
            else { return false }
            let rgb = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent].map { Int($0 * 255) }
            if previous != rgb.description {
                previous = rgb.description
                print("Fixture \(card.rawValue) RGB \(previous)")
            }
            return Card(red: rgb[0], green: rgb[1], blue: rgb[2]) == card
        }
    }

    private static func exercisePause(_ model: AppModel, fixture: ScrollingCaptureController.CaptureWindowTarget) throws {
        let service = model.recorder
        ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
        RunLoop.main.run(until: Date().addingTimeInterval(0.75))
        var requestedFiles = false
        service.gifDestinations = { requestedFiles = true; return nil }
        if model.recordingEnabled { model.performCommand("record.gif") } else { service.convertGIF() }
        service.pauseResume()
        try wait("confirmed pause") { service.state == .paused }
        guard service.state == .paused, !requestedFiles, !service.converting else {
            throw UserFacingError("Smoke: GIF command interrupted pause")
        }
        let paused = service.elapsed
        try showCard(.red, on: fixture)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        try showCard(.green, on: fixture)
        guard service.state == .paused, service.elapsed == paused else { throw UserFacingError("Smoke: recording did not stay paused") }
        service.pauseResume()
        try wait("confirmed resume") { service.state == .recording }
        // Trigger fresh window frames after C was already visible at resume.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        ScrollingCaptureSmokeChecks.scrollFixture(pid: fixture.pid)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
    }

    static func runLive(display: CaptureDisplayGeometry, fixture: ScrollingCaptureController.CaptureWindowTarget,
                        primaryTop: CGFloat, destination: URL) throws {
        let region = CGRect(x: fixture.bounds.midX - 160, y: fixture.bounds.midY - 96, width: 320, height: 192)
        let global = CGRect(x: region.minX, y: primaryTop - region.maxY, width: region.width, height: region.height)
        guard ProcessInfo.processInfo.arguments.contains("--scroll-fixture-check"),
              NSRunningApplication(processIdentifier: fixture.pid)?.bundleIdentifier == "app.itools.scrollfixturedebug",
              fixture.id != kCGNullWindowID, fixture.bounds.contains(region), display.frame.contains(global), CGPreflightScreenCaptureAccess(),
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
        defer { requestCard(nil, pid: fixture.pid) }
        let model = AppModel()
        let service = model.recorder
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
        try showCard(.blue, on: fixture)
        service.prepare(destination: movie, audioOnly: false, region: pixels, displayID: display.id)
        service.controls.advance()
        try checkFixture()
        service.controls.advance()
        try wait("real capture start") { service.state == .recording || service.state == .idle }
        guard service.state == .recording, let bar = service.controls.panel, !bar.frame.intersects(global),
              !service.microphone else { throw UserFacingError("Smoke: recording mini controls missing, misplaced or mic enabled") }
        try exercisePause(model, fixture: fixture)
        service.stop()
        try wait("real recording result") { service.state == .idle && service.resultPanel != nil }
        let asset = AVURLAsset(url: movie)
        guard service.latest == movie, !bar.isVisible, asset.duration.seconds > 0.6,
              asset.tracks(withMediaType: .audio).isEmpty,
              let size = asset.tracks(withMediaType: .video).first?.naturalSize,
              size == pixels.size || size == region.size else { throw UserFacingError("Smoke: missing or incorrectly cropped silent recording") }
        let counts = try readCards(asset)
        guard counts.passed else { throw UserFacingError("Smoke: region pause frame check failed, \(counts)") }
        print("PASS: every region frame checked after GIF command and pause, \(counts)")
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
        let model = AppModel()
        let service = model.recorder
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
        try showCard(.blue, on: fixture)
        service.prepare(destination: movie, audioOnly: false, region: nil, displayID: choice.displayID, window: source)
        service.controls.advance()
        try wait("isolated window start") { service.state == .recording || service.state == .idle }
        guard service.state == .recording, service.mode == .window, service.controls.panel?.isVisible == true else {
            throw UserFacingError("Smoke: window start failed " + (failure ?? service.state.rawValue))
        }
        cover.orderFrontRegardless()
        try exercisePause(model, fixture: fixture)
        service.stop(); cover.orderOut(nil)
        try wait("isolated window save") { service.state == .idle }
        let asset = AVURLAsset(url: movie)
        guard service.latest == movie, (1.3...2.1).contains(asset.duration.seconds),
              asset.tracks(withMediaType: .audio).isEmpty else {
            throw UserFacingError("Smoke: window recording duration \(asset.duration.seconds) or save failed " + (failure ?? ""))
        }
        let counts = try readCards(asset)
        guard counts.passed else { throw UserFacingError("Smoke: window pause frame check failed, \(counts)") }
        print("PASS: every window frame checked under a magenta cover after GIF command and pause, \(counts)")
        try wait("window result card") { service.resultPanel != nil }
        service.resultPanel?.performPrimary()
        try exerciseTrim(service, source: movie, destination: destination)
        print("PASS: isolated application window, occlusion, pause removed from \(asset.duration.seconds) s MOV, result card and MP4 trim")
    }
}

private extension RecordingSmokeChecks {
    static func verifyGIFGuard(movie: URL, destination: URL) throws {
        let model = AppModel()
        let service = model.recorder
        let gif = destination.appendingPathComponent("test-\(UUID()).gif")
        defer { try? FileManager.default.removeItem(at: gif) }
        var opened = false, requests = 0
        model.showWindow = { opened = true }
        service.gifDestinations = { requests += 1; return (movie, gif) }
        for state in [RecordingService.State.preparing, .starting, .recording, .pausing, .paused, .resuming, .stopping] {
            service.state = state
            service.convertGIF()
            if model.recordingEnabled { model.performCommand("record.gif") }
            guard !opened, requests == 0, !service.converting, service.state == state,
                  service.controls.commandHint?.contains("保存后再转 GIF") == true else {
                throw UserFacingError("Smoke: GIF command interrupted an active recording or missed the controls hint")
            }
            service.controls.dismiss()
            guard service.controls.commandHint == nil else { throw UserFacingError("Smoke: stale recording controls hint") }
        }
        service.state = .idle
        service.convertGIF()
        try wait("idle GIF conversion") { !service.converting }
        guard requests == 1, service.latest == gif, NSImage(contentsOf: gif) != nil else {
            throw UserFacingError("Smoke: idle conversion did not produce a readable GIF")
        }
        print("PASS: GIF conversion skips file panels and navigation in all active recording states, idle MOV exports a readable GIF")
    }
}
