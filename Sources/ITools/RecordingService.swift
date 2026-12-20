import AppKit
import AVFoundation
import Combine
import ImageIO
import UniformTypeIdentifiers
import IToolsCore

final class RecordingService: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate, AVCaptureFileOutputDelegate {
    enum State: String { case idle = "未录制", preparing = "准备中", starting = "正在启动", recording = "录制中", pausing = "正在暂停", paused = "已暂停", resuming = "正在继续", stopping = "正在保存" }
    @Published var state: State = .idle
    @Published var elapsed: TimeInterval = 0
    @Published var microphone = false
    @Published var deviceID = ""
    @Published var fps = 30
    @Published var showCursor = true
    @Published var mode: RecordingMode = .display
    @Published var countdownSeconds = 3
    private(set) var windowSource: RecordingWindowSource?
    private(set) var sourceTitle = ""
    var shortcut: (String) -> String? = { _ in nil }
    var showRecovery: (() -> Void)?
    enum RecoveryReason: String {
        case moveFailed = "无法移到保存位置", interrupted = "录制不完整"
        case destinationChanged = "保存位置已变化，未覆盖原文件"
    }
    enum Outcome {
        case saved(URL)
        case retained(URL, RecoveryReason, playable: Bool, detail: String)
        case failed(String)
        case checkFiles(URL, URL)

        func copyRetained(to target: URL) throws {
            guard case .retained(let file, _, true, _) = self else { throw UserFacingError("没有可播放的录制副本。") }
            try RecordingRecovery(file, playable: true).copy(to: target)
        }
    }
    @Published private(set) var outcome: Outcome?
    @Published private(set) var recoveries: [RecordingRecovery]
    private let recoveryStore: String

    init(recoveryStore: String = "recording-recoveries.json") {
        self.recoveryStore = recoveryStore
        let stored = Storage.load([RecordingRecovery].self, recoveryStore, fallback: [])
        recoveries = stored
        super.init()
        guard !stored.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for item in stored where item.other == nil {
                guard item.isOriginal, Self.canPlay(item.file) else { continue }
                DispatchQueue.main.async { [weak self] in
                    guard let self, let index = self.recoveries.firstIndex(of: item) else { return }
                    self.recoveries[index].playable = true
                }
            }
        }
    }

    var latest: URL? {
        guard case .saved(let url) = outcome else { return nil }
        return url
    }
    @Published var converting = false
    let controls = RecordingControls()
    private(set) var resultPanel: QuickResultPanel?
    private(set) var trimPanel: RecordingTrimPanel?
    private var preparation: UUID?
    private var resultSource: CGRect?
    private let queue = DispatchQueue(label: "itools.recording", qos: .userInitiated)
    private(set) lazy var audioPreview = RecordingAudioPreview(queue: queue)
    private var session: AVCaptureSession?
    private var output: AVCaptureFileOutput?
    private let resumeLock = NSLock()
    struct ResumeBoundary {
        let time: CMTime
        var tracks: Set<CMMediaType>

        mutating func accepts(_ type: CMMediaType, at timestamp: CMTime) -> Bool {
            guard timestamp.isNumeric, timestamp >= time else { return false }
            tracks.remove(type)
            return tracks.isEmpty
        }
    }
    private var pendingResume: (output: AVCaptureFileOutput, boundary: ResumeBoundary)?
    private var windowSession: WindowRecordingSession?
    private var ticker: Timer?
    private var started: Date?
    private var pausedAt: Date?
    private var pausedDuration: TimeInterval = 0
    private var currentDestination: RecordingDestination?
    private var observer: NSObjectProtocol?
    var audioDevices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInMicrophone, .externalUnknown], mediaType: .audio, position: .unspecified).devices
    }
    var isActive: Bool { state != .idle }
    var elapsedLabel: String { String(format: "%02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60) }

    func start(audioOnly: Bool = false, region: CGRect? = nil, displayID: CGDirectDisplayID = CGMainDisplayID(),
               window: RecordingWindowSource? = nil) {
        guard state == .idle, !converting else { return }
        guard audioOnly || Permissions.requireScreen() else { return }
        guard let destination = Panels.save(name: "iTools-" + CaptureService.timestamp() + (audioOnly ? ".m4a" : ".mov"), types: [audioOnly ? "m4a" : "mov"]) else { return }
        prepare(destination: destination, audioOnly: audioOnly, region: region, displayID: displayID, window: window)
    }

    func prepare(destination: URL, audioOnly: Bool, region: CGRect?, displayID: CGDirectDisplayID,
                 window: RecordingWindowSource? = nil) {
        guard state == .idle else { return }
        let target: RecordingDestination
        do { target = try RecordingDestination(destination) }
        catch { NoticeCenter.shared.report(error); return }
        windowSource = window
        sourceTitle = window?.title ?? (audioOnly ? "仅录音" : "自定义区域")
        mode = audioOnly ? .audio : window != nil ? .window : region != nil ? .region : .display
        let token = UUID()
        preparation = token; state = .preparing; elapsed = 0
        var confirmedInput: String?
        let begin: (CGRect?) -> Void = { [weak self] area in
            guard let self, self.preparation == token else { return }
            self.preparation = nil; self.state = .starting
            self.record(destination: target, audioOnly: audioOnly, region: area, displayID: displayID, audioInput: confirmedInput)
        }
        let confirm = { [weak self] in
            guard let self, self.preparation == token else { return }
            guard audioOnly || self.microphone else { self.controls.startCountdown(); return }
            confirmedInput = audioOnly ? self.deviceID : self.audioPreview.source?.id
            guard let selected = confirmedInput else {
                self.stop(); NoticeCenter.shared.report(UserFacingError("音频设备已断开，请重新选择输入设备。")); return
            }
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                DispatchQueue.main.async {
                    guard self.preparation == token else { return }
                    if !allowed {
                        self.stop(); PermissionCenter.shared.show(.microphone, operation: "录音", next: .audio)
                    } else if audioOnly {
                        begin(nil)
                    } else {
                        if self.audioPreview.level.state == .needsPermission {
                            self.audioPreview.prepare(enabled: true, id: selected, devices: self.audioDevices)
                        }
                        self.controls.startCountdown()
                    }
                }
            }
        }
        if audioOnly { confirm(); return }
        guard let screen = NSScreen.screens.first(where: { $0.captureGeometry?.id == displayID }),
              let display = screen.captureGeometry else {
            stop(); NoticeCenter.shared.report(UserFacingError("所选显示器已断开，请重新选择。")); return
        }
        if mode == .display { sourceTitle = screen.localizedName }
        QuickResultPanel.dismissAll()
        trimPanel?.close()
        controls.present(self, display: display, region: region, confirm: confirm, begin: begin)
    }

    private func record(destination: RecordingDestination, audioOnly: Bool, region: CGRect?, displayID: CGDirectDisplayID, audioInput: String?) {
        // Keep any existing destination until the recording has finished successfully.
        let temporary = destination.url.deletingLastPathComponent().appendingPathComponent(".itools-recording-" + UUID().uuidString + (audioOnly ? ".m4a" : ".mov"))
        let fps = fps, cursor = showCursor
        currentDestination = destination
        let geometry = NSScreen.screens.first { $0.captureGeometry?.id == displayID }?.captureGeometry
        let window = windowSource
        resultSource = window?.frame ?? region.flatMap { geometry?.globalPoints(from: $0) }
        // RegionSelector returns backing pixels, AVCaptureScreenInput requires display-local points.
        let crop = region == nil ? nil : resultSource.flatMap { geometry?.localPoints(fromGlobal: $0) }
        guard audioOnly || (geometry != nil && (region == nil || crop != nil)) else {
            controls.dismiss(restore: true); currentDestination = nil; windowSource = nil; state = .idle
            NoticeCenter.shared.report(UserFacingError("所选显示区域已变化，请重新框选。")); return
        }
        self.queue.async {
            do {
                if let window {
                    guard #available(macOS 12.3, *) else { throw UserFacingError("应用窗口录制需要 macOS 12.3 或更高版本。") }
                    let recording = WindowRecording(queue: self.queue, windowID: window.id, pid: window.pid,
                        fps: fps, showCursor: cursor, audioInput: audioInput, url: temporary,
                        onStart: { [weak self] in self?.recordingStarted() },
                        onFinish: { [weak self] error in self?.recordingFinished(temporary, movie: true, error: error) })
                    self.windowSession = recording
                    recording.start()
                    return
                }
                let session = AVCaptureSession(); session.beginConfiguration()
                if !audioOnly {
                    guard let screen = AVCaptureScreenInput(displayID: displayID) else { throw UserFacingError("所选显示器不可录制。") }
                    screen.minFrameDuration = CMTime(value: 1, timescale: Int32(fps))
                    screen.capturesCursor = cursor; screen.capturesMouseClicks = cursor
                    if let crop { screen.cropRect = crop }
                    guard session.canAddInput(screen) else { throw UserFacingError("无法配置屏幕录制输入。") }
                    session.addInput(screen)
                    if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
                }
                if let selected = audioInput {
                    let device: AVCaptureDevice?
                    if selected.isEmpty { device = AVCaptureDevice.default(for: .audio) }
                    else {
                        device = AVCaptureDevice(uniqueID: selected)
                        guard device?.isConnected == true, device?.hasMediaType(.audio) == true else { throw UserFacingError("所选音频设备已断开，请重新选择麦克风或虚拟音频设备。") }
                    }
                    guard let device = device else { throw UserFacingError("未找到音频输入设备。请连接麦克风或虚拟音频设备。") }
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { throw UserFacingError("所选音频设备无法录制。") }
                    session.addInput(input)
                }
                let fileOutput: AVCaptureFileOutput = audioOnly ? AVCaptureAudioFileOutput() : AVCaptureMovieFileOutput()
                guard session.canAddOutput(fileOutput) else { throw UserFacingError("无法创建录制文件。") }
                fileOutput.delegate = self
                session.addOutput(fileOutput); session.commitConfiguration()
                self.session = session; self.output = fileOutput
                self.observer = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self] note in
                    if let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error { NoticeCenter.shared.report(error) }
                    self?.stop()
                }
                session.startRunning()
                guard session.isRunning else { throw UserFacingError("无法启动录制，请检查设备和权限。") }
                if let audio = fileOutput as? AVCaptureAudioFileOutput {
                    audio.startRecording(to: temporary, outputFileType: .m4a, recordingDelegate: self)
                } else if let movie = fileOutput as? AVCaptureMovieFileOutput {
                    movie.startRecording(to: temporary, recordingDelegate: self)
                }
            } catch {
                self.cleanup()
                DispatchQueue.main.async {
                    self.controls.dismiss(restore: true); self.currentDestination = nil; self.windowSource = nil
                    self.state = .idle; NoticeCenter.shared.report(error)
                }
            }
        }
    }
    func selectRegion() {
        guard state == .idle, !converting, Permissions.requireScreen() else { return }
        RegionSelector.shared.select { [weak self] id, rect in self?.start(region: rect, displayID: id) }
    }
    func pauseResume() {
        guard state == .recording || state == .paused else { return }
        let pausing = state == .recording
        state = pausing ? .pausing : .resuming
        controls.updateStatus()
        queue.async {
            if let window = self.windowSession {
                if pausing { window.pause() } else { window.resume() }
                self.confirmPause(pausing)
            } else if pausing { self.output?.pauseRecording() }
            else { self.resumeWhenCurrent() }
        }
    }

    // File outputs can deliver buffered samples captured while paused, even after didPause.
    // Resume only at a sample boundary once all recorded tracks have reached the new time.
    private func resumeWhenCurrent() {
        guard let output, let session else { return }
        let clock: CMClock?
        if #available(macOS 12.3, *) { clock = session.synchronizationClock }
        else { clock = session.masterClock }
        let tracks = Set(output.connections.flatMap(\.inputPorts).compactMap { port -> CMMediaType? in
            switch port.mediaType { case .video: return kCMMediaType_Video; case .audio: return kCMMediaType_Audio; default: return nil }
        })
        guard let clock, !tracks.isEmpty else { resumeFailed(); return }
        let time = CMClockGetTime(clock)
        resumeLock.lock()
        pendingResume = (output, ResumeBoundary(time: time, tracks: tracks))
        resumeLock.unlock()
        queue.asyncAfter(deadline: .now() + 3) { [weak self, weak output] in
            guard let self, let output else { return }
            self.resumeLock.lock()
            let pending = self.pendingResume?.output === output && self.pendingResume?.boundary.time == time
            if pending { self.pendingResume = nil }
            self.resumeLock.unlock()
            if pending { self.resumeFailed() }
        }
    }
    private func resumeFailed() {
        DispatchQueue.main.async {
            guard self.state == .resuming else { return }
            self.state = .paused
            self.controls.updateStatus()
            NoticeCenter.shared.report(UserFacingError("无法确认输入已恢复，录制仍暂停。请检查设备后重试或停止保存。"))
        }
    }
    func fileOutputShouldProvideSampleAccurateRecordingStart(_ output: AVCaptureFileOutput) -> Bool { true }
    func fileOutput(_ output: AVCaptureFileOutput, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        resumeLock.lock()
        guard pendingResume?.output === output,
              let type = sampleBuffer.formatDescription?.mediaType,
              pendingResume?.boundary.accepts(type.rawValue, at: sampleBuffer.presentationTimeStamp) == true
        else { resumeLock.unlock(); return }
        pendingResume = nil
        resumeLock.unlock()
        output.resumeRecording()
    }
    private func cancelResume() {
        resumeLock.lock()
        pendingResume = nil
        resumeLock.unlock()
    }

    func fileOutput(_ output: AVCaptureFileOutput, didPauseRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        confirmPause(true, output: output)
    }
    func fileOutput(_ output: AVCaptureFileOutput, didResumeRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        confirmPause(false, output: output)
    }
    func confirmPause(_ paused: Bool, output: AVCaptureFileOutput? = nil) {
        DispatchQueue.main.async {
            guard self.state == (paused ? .pausing : .resuming),
                  output == nil || output === self.output else { return }
            if paused {
                let now = Date()
                self.pausedAt = now
                if let start = self.started { self.elapsed = now.timeIntervalSince(start) - self.pausedDuration }
            } else if let pause = self.pausedAt {
                self.pausedDuration += Date().timeIntervalSince(pause)
                self.pausedAt = nil
            }
            self.state = paused ? .paused : .recording
            self.controls.updateStatus()
        }
    }
    func stop() {
        if state == .preparing {
            preparation = nil; controls.dismiss(restore: true); windowSource = nil; state = .idle
            return
        }
        if state == .starting {
            state = .stopping
            queue.async { self.windowSession?.stop() }
            return
        }
        guard state == .recording || state == .paused || state == .pausing || state == .resuming else { return }
        state = .stopping; ticker?.invalidate(); ticker = nil; controls.dismiss()
        queue.async { self.cancelResume(); self.windowSession?.stop(); self.output?.stopRecording() }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let port = connections.flatMap(\.inputPorts).first { $0.mediaType == .audio }
        let input = port?.input as? AVCaptureDeviceInput
        recordingStarted(audioDevice: input?.device.localizedName)
    }
    func recordingStarted(audioDevice: String? = nil) {
        DispatchQueue.main.async {
            if self.state == .stopping { self.queue.async { self.output?.stopRecording() }; return }
            if self.mode == .audio {
                self.sourceTitle = "仅录音 · " + (audioDevice ?? "音频输入已开启")
            }
            self.state = .recording; self.started = Date(); self.pausedDuration = 0; self.elapsed = 0
            self.controls.started(self)
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self = self, self.state == .recording, let start = self.started else { return }
                self.elapsed = Date().timeIntervalSince(start) - self.pausedDuration
                self.controls.updateStatus()
            }
            self.ticker = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        recordingFinished(outputFileURL, movie: output is AVCaptureMovieFileOutput, error: error)
    }
    private func recordingFinished(_ outputFileURL: URL, movie: Bool, error: Error?) {
        DispatchQueue.main.async {
            self.ticker?.invalidate(); self.ticker = nil; self.controls.dismiss(restore: self.state == .starting)
            self.windowSource = nil
            self.state = .stopping
            let destination = self.currentDestination
            self.currentDestination = nil
            self.queue.async {
                self.cleanup()
                let result = Self.finish(outputFileURL, destination: destination, error: error)
                DispatchQueue.main.async { self.presentCompletion(result, movie: movie) }
            }
        }
    }

    func presentCompletion(_ result: Outcome, movie: Bool) {
        outcome = result; state = .idle
        switch result {
        case .saved(let url):
            NoticeCenter.shared.success("录制已保存：" + url.lastPathComponent)
            if movie { showResult(url) }
        case .retained(let url, let reason, let playable, let detail):
            let warning = rememberRecovery(RecordingRecovery(url, playable: playable))
            if reason == .destinationChanged || reason == .moveFailed { showRecovery?() }
            NoticeCenter.shared.report(UserFacingError("\(reason.rawValue)。\(detail)\n已保留原件：\(url.path)" + warning))
        case .checkFiles(let target, let other):
            let warning = rememberRecovery(RecordingRecovery(other, other: target))
            showRecovery?()
            NoticeCenter.shared.report(UserFacingError("保存时文件发生冲突，无法确认最终位置。请核对两份文件。\n\(target.path)\n\(other.path)" + warning))
        case .failed(let detail):
            NoticeCenter.shared.report(UserFacingError("录制失败，未生成文件。\(detail)"))
        }
    }

    static func finish(_ file: URL, destination: RecordingDestination?, error: Error?) -> Outcome {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return .failed(error?.localizedDescription ?? "请检查磁盘空间与权限。") }
        let playable = canPlay(file)
        let successful = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        guard successful, playable, let destination else {
            return .retained(file, .interrupted, playable: playable, detail: error?.localizedDescription ?? "无法确认录制内容完整。")
        }
        do {
            switch try destination.save(file) {
            case .saved: return .saved(destination.url)
            case .changed:
                return .retained(file, .destinationChanged, playable: true,
                                 detail: "请在主窗口的「录屏」页点「另存副本」，使用新的文件名。")
            case .checkBothFiles: return .checkFiles(destination.url, file)
            }
        } catch {
            return .retained(file, .moveFailed, playable: true, detail: error.localizedDescription)
        }
    }

    private static func canPlay(_ file: URL) -> Bool {
        let asset = AVURLAsset(url: file)
        guard asset.isPlayable, asset.duration.seconds.isFinite, asset.duration.seconds > 0 else { return false }
        if file.pathExtension == "m4a" {
            return (try? AVAudioFile(forReading: file).length) ?? 0 > 0
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 160, height: 100)
        return (try? generator.copyCGImage(at: .zero, actualTime: nil)) != nil
    }

    private func rememberRecovery(_ item: RecordingRecovery) -> String {
        recoveries = [item] + recoveries.filter { $0.id != item.id }
        do { try Storage.save(recoveries, recoveryStore); return "" }
        catch { return "\n恢复提示未能保存，请记下文件位置。\(error.localizedDescription)" }
    }

    func dismissRecovery(_ item: RecordingRecovery) {
        guard !converting, !isActive, recoveries.contains(item) else { return }
        let remaining = recoveries.filter { $0.id != item.id }
        do {
            try Storage.save(remaining, recoveryStore)
            recoveries = remaining
            switch outcome {
            case .retained(let file, _, _, _) where file == item.file: outcome = nil
            case .checkFiles(_, let other) where other == item.file: outcome = nil
            default: break
            }
        } catch { NoticeCenter.shared.report(UserFacingError("移除恢复提示失败，原件仍保留。\(error.localizedDescription)")) }
    }

    func verifyRecovery(_ item: RecordingRecovery) -> Bool {
        guard recoveries.contains(item), item.playable, item.isOriginal else {
            NoticeCenter.shared.report(UserFacingError("原件已变化或无法确认可播放，请在访达中核对。"))
            return false
        }
        return true
    }

    func saveRecoveryCopy(_ item: RecordingRecovery, to destination: URL? = nil) {
        guard !converting, !isActive, verifyRecovery(item),
              let target = destination ?? Panels.save(name: "Recovered-" + CaptureService.timestamp() + "." + item.file.pathExtension,
                                                       types: [item.file.pathExtension]) else { return }
        converting = true
        queue.async {
            do {
                try item.copy(to: target)
                DispatchQueue.main.async {
                    self.converting = false
                    self.dismissRecovery(item)
                    self.outcome = .saved(target)
                    NoticeCenter.shared.success("已另存副本，原件保留在原位置。")
                }
            } catch {
                DispatchQueue.main.async { self.converting = false }
                NoticeCenter.shared.report(error)
            }
        }
    }
    private func showResult(_ url: URL, exportedFrom editorFrame: CGRect? = nil) {
        let source = editorFrame ?? resultSource
        queue.async {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width: 480, height: 300)
            let thumbnail = try? generator.copyCGImage(at: .zero, actualTime: nil)
            DispatchQueue.main.async {
                guard self.latest == url, !self.isActive, self.trimPanel == nil else { return }
                let image = thumbnail.map { NSImage(cgImage: $0, size: .zero) } ?? NSWorkspace.shared.icon(forFile: url.path)
                let card = QuickResultPanel(image: image, file: url, title: editorFrame == nil ? "视频已保存" : "已导出裁剪副本",
                                            primary: editorFrame == nil ? "裁剪" : "播放", primarySymbol: editorFrame == nil ? "scissors" : "play.fill",
                                            secondary: "在访达显示", secondarySymbol: "folder", duration: 8)
                card.onPrimary = { [weak self] frame in
                    if editorFrame != nil { NSWorkspace.shared.open(url) }
                    else { self?.showTrim(url, from: frame) }
                }
                card.onSecondary = { _ in NSWorkspace.shared.activateFileViewerSelecting([url]) }
                card.onDismiss = { [weak self] in self?.resultPanel = nil }
                self.resultPanel = card; card.present(from: source)
            }
        }
    }
    private func cleanup() {
        windowSession = nil
        cancelResume(); session?.stopRunning(); output?.delegate = nil; session = nil; output = nil
        if let observer = observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
    }
    var gifDestinations: () -> (URL, URL)? = {
        guard let input = Panels.chooseFiles(types: ["mov", "mp4", "m4v"], multiple: false).first,
              let url = Panels.save(name: input.deletingPathExtension().lastPathComponent + ".gif", types: ["gif"]) else { return nil }
        return (input, url)
    }
    func convertGIF() {
        guard !isActive else {
            controls.showGIFRestriction()
            NoticeCenter.shared.success("请等待录制停止并保存完成后再转为 GIF")
            return
        }
        guard !converting, let (input, url) = gifDestinations(), !isActive, !converting else { return }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".itools-gif-" + UUID().uuidString + ".gif")
        converting = true
        queue.async {
            do {
                let asset = AVURLAsset(url: input); let duration = CMTimeGetSeconds(asset.duration)
                guard duration.isFinite, duration > 0, duration <= 30 else { throw UserFacingError("GIF 转换支持 30 秒以内的视频，请先裁剪。") }
                let generator = AVAssetImageGenerator(asset: asset); generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 720, height: 720)
                let frameCount = max(1, Int(ceil(duration * 10)))
                guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.gif.identifier as CFString, frameCount, nil) else { throw UserFacingError("无法创建 GIF 文件。") }
                CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
                for index in 0..<frameCount {
                    let image = try generator.copyCGImage(at: CMTime(seconds: Double(index)/10, preferredTimescale: 600), actualTime: nil)
                    CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
                }
                guard CGImageDestinationFinalize(destination) else { throw UserFacingError("GIF 编码失败，请检查存储空间。") }
                if FileManager.default.fileExists(atPath: url.path) { _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary) }
                else { try FileManager.default.moveItem(at: temporary, to: url) }
                DispatchQueue.main.async { self.converting = false; self.outcome = .saved(url); NoticeCenter.shared.success("GIF 已导出（10 fps，最长边 720px）") }
            } catch { try? FileManager.default.removeItem(at: temporary); DispatchQueue.main.async { self.converting = false }; NoticeCenter.shared.report(error) }
        }
    }
    func exportVideo(trim: Bool) {
        guard !converting, let input = Panels.chooseFiles(types: ["mov", "mp4", "m4v"], multiple: false).first else { return }
        if trim { showTrim(input); return }
        guard let destination = Panels.save(name: "Export-" + CaptureService.timestamp() + ".mp4", types: ["mp4"]) else { return }
        export(AVURLAsset(url: input), range: nil, to: destination)
    }

    func showTrim(_ url: URL, from source: CGRect? = nil) {
        guard !converting else { NoticeCenter.shared.report(UserFacingError("请等待当前视频导出完成。")); return }
        do {
            let editor = try RecordingTrimPanel(url: url)
            editor.onExport = { [weak self, weak editor] asset, range in
                guard let self, !self.converting, let editor else { return }
                editor.orderOut(nil)
                guard let destination = Panels.save(name: "Trim-" + CaptureService.timestamp() + ".mp4", types: ["mp4"]) else {
                    editor.makeKeyAndOrderFront(nil); return
                }
                if !self.export(asset, range: range, to: destination, editor: editor) { editor.makeKeyAndOrderFront(nil) }
            }
            editor.onDismiss = { [weak self] in self?.trimPanel = nil }
            trimPanel?.close(); resultPanel?.close()
            trimPanel = editor; editor.present(from: source)
        } catch { NoticeCenter.shared.report(error) }
    }

    @discardableResult
    func export(_ asset: AVURLAsset, range: CMTimeRange?, to destination: URL, editor: RecordingTrimPanel? = nil) -> Bool {
        guard !converting else { return false }
        if range != nil {
            let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
            let sourceID = try? asset.url.resourceValues(forKeys: key).fileResourceIdentifier
            let targetID = try? destination.resourceValues(forKeys: key).fileResourceIdentifier
            if asset.url.resolvingSymlinksInPath() == destination.resolvingSymlinksInPath() ||
                (targetID != nil && sourceID?.isEqual(targetID) == true) {
                NoticeCenter.shared.report(UserFacingError("请将裁剪副本保存到原视频以外的位置。"))
                return false
            }
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: range != nil ? AVAssetExportPresetHighestQuality : AVAssetExportPreset1280x720),
              exporter.supportedFileTypes.contains(.mp4) else {
            NoticeCenter.shared.report(UserFacingError("此视频不支持当前导出格式，请选择其他视频。")); return false
        }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".itools-export-" + UUID().uuidString + ".mp4")
        exporter.outputURL = temporary; exporter.outputFileType = .mp4; exporter.shouldOptimizeForNetworkUse = true
        if let range = range { exporter.timeRange = range }
        converting = true
        editor?.showExport(exporter, to: destination)
        exporter.exportAsynchronously {
            DispatchQueue.main.async {
                self.converting = false
                editor?.endExport()
                if exporter.status == .cancelled || editor?.cancelledExport == true {
                    try? FileManager.default.removeItem(at: temporary)
                    return
                }
                do {
                    guard exporter.status == .completed else { throw exporter.error ?? UserFacingError("视频导出失败。") }
                    if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary) }
                    else { try FileManager.default.moveItem(at: temporary, to: destination) }
                    self.outcome = .saved(destination); NoticeCenter.shared.success("视频已导出")
                    if let editor {
                        let frame = editor.frame
                        editor.close()
                        self.showResult(destination, exportedFrom: frame)
                    }
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    NoticeCenter.shared.report(error)
                }
            }
        }
        return true
    }
}
