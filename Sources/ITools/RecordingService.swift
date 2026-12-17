import AppKit
import AVFoundation
import Combine
import ImageIO
import UniformTypeIdentifiers
import IToolsCore

final class RecordingService: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    enum State: String { case idle = "未录制", preparing = "准备中", starting = "正在启动", recording = "录制中", paused = "已暂停", stopping = "正在保存" }
    @Published var state: State = .idle
    @Published var elapsed: TimeInterval = 0
    @Published var microphone = false
    @Published var deviceID = ""
    @Published var fps = 30
    @Published var showCursor = true
    @Published var latest: URL?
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
    private var ticker: Timer?
    private var started: Date?
    private var pausedAt: Date?
    private var pausedDuration: TimeInterval = 0
    private var currentURL: URL?
    private var observer: NSObjectProtocol?
    var audioDevices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInMicrophone, .externalUnknown], mediaType: .audio, position: .unspecified).devices
    }
    var isActive: Bool { state != .idle }
    var elapsedLabel: String { String(format: "%02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60) }

    func start(audioOnly: Bool = false, region: CGRect? = nil, displayID: CGDirectDisplayID = CGMainDisplayID()) {
        guard state == .idle else { return }
        guard audioOnly || Permissions.requireScreen() else { return }
        guard let destination = Panels.save(name: "iTools-" + CaptureService.timestamp() + (audioOnly ? ".m4a" : ".mov"), types: [audioOnly ? "m4a" : "mov"]) else { return }
        prepare(destination: destination, audioOnly: audioOnly, region: region, displayID: displayID)
    }

    func prepare(destination: URL, audioOnly: Bool, region: CGRect?, displayID: CGDirectDisplayID) {
        guard state == .idle else { return }
        let token = UUID()
        preparation = token; state = .preparing; elapsed = 0
        var confirmedInput: String?
        let begin: (CGRect?) -> Void = { [weak self] area in
            guard let self, self.preparation == token else { return }
            self.preparation = nil; self.state = .starting
            self.record(destination: destination, audioOnly: audioOnly, region: area, displayID: displayID, audioInput: confirmedInput)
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
        guard let display = NSScreen.screens.compactMap(\.captureGeometry).first(where: { $0.id == displayID }) else {
            stop(); NoticeCenter.shared.report(UserFacingError("所选显示器已断开，请重新选择。")); return
        }
        QuickResultPanel.dismissAll()
        trimPanel?.close()
        controls.present(self, display: display, region: region, confirm: confirm, begin: begin)
    }

    private func record(destination: URL, audioOnly: Bool, region: CGRect?, displayID: CGDirectDisplayID, audioInput: String?) {
        // Keep any existing destination until the recording has finished successfully.
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".itools-recording-" + UUID().uuidString + (audioOnly ? ".m4a" : ".mov"))
        let fps = fps, cursor = showCursor
        currentURL = destination
        let geometry = NSScreen.screens.first { $0.captureGeometry?.id == displayID }?.captureGeometry
        resultSource = region.flatMap { geometry?.globalPoints(from: $0) }
        // RegionSelector returns backing pixels, AVCaptureScreenInput requires display-local points.
        let crop = resultSource.flatMap { geometry?.localPoints(fromGlobal: $0) }
        guard region == nil || crop != nil else {
            controls.dismiss(restore: true); state = .idle
            NoticeCenter.shared.report(UserFacingError("所选显示区域已变化，请重新框选。")); return
        }
        self.queue.async {
            do {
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
                DispatchQueue.main.async { self.controls.dismiss(restore: true); self.state = .idle; NoticeCenter.shared.report(error) }
            }
        }
    }
    func selectRegion() {
        guard state == .idle, Permissions.requireScreen() else { return }
        RegionSelector.shared.select { [weak self] id, rect in self?.start(region: rect, displayID: id) }
    }
    func pauseResume() {
        guard state == .recording || state == .paused else { return }
        if state == .recording {
            state = .paused; pausedAt = Date(); queue.async { self.output?.pauseRecording() }
        } else {
            if let pause = pausedAt { pausedDuration += Date().timeIntervalSince(pause) }
            pausedAt = nil; state = .recording; queue.async { self.output?.resumeRecording() }
        }
        controls.updateStatus()
    }
    func stop() {
        if state == .preparing {
            preparation = nil; controls.dismiss(restore: true); state = .idle
            return
        }
        if state == .starting { state = .stopping; return }
        guard state == .recording || state == .paused else { return }
        state = .stopping; ticker?.invalidate(); ticker = nil; controls.dismiss()
        queue.async { self.output?.stopRecording() }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            if self.state == .stopping { self.queue.async { output.stopRecording() }; return }
            self.state = .recording; self.started = Date(); self.pausedDuration = 0; self.elapsed = 0
            self.controls.started()
            self.ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self = self, self.state == .recording, let start = self.started else { return }
                self.elapsed = Date().timeIntervalSince(start) - self.pausedDuration
                self.controls.updateStatus()
            }
        }
    }
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let successful = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        queue.async {
            self.cleanup()
            DispatchQueue.main.async {
                self.ticker?.invalidate(); self.ticker = nil; self.controls.dismiss()
                self.state = .idle
                if successful, let destination = self.currentURL {
                    do {
                        if FileManager.default.fileExists(atPath: destination.path) {
                            _ = try FileManager.default.replaceItemAt(destination, withItemAt: outputFileURL)
                        } else { try FileManager.default.moveItem(at: outputFileURL, to: destination) }
                        self.latest = destination; NoticeCenter.shared.success("录制已保存：" + destination.lastPathComponent)
                        if output is AVCaptureMovieFileOutput { self.showResult(destination) }
                    } catch { self.latest = outputFileURL; NoticeCenter.shared.report(UserFacingError("录制已保留于 \(outputFileURL.path)，但移动到目标位置失败：\(error.localizedDescription)")) }
                } else {
                    // Keep partial output available for recovery instead of deleting potentially valuable content.
                    self.latest = FileManager.default.fileExists(atPath: outputFileURL.path) ? outputFileURL : nil
                    NoticeCenter.shared.report(error ?? UserFacingError("录制失败，请检查磁盘空间与权限。"))
                }
            }
        }
    }
    private func showResult(_ url: URL) {
        let source = resultSource
        queue.async {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width: 480, height: 300)
            let thumbnail = try? generator.copyCGImage(at: .zero, actualTime: nil)
            DispatchQueue.main.async {
                guard self.latest == url, !self.isActive, self.trimPanel == nil else { return }
                let image = thumbnail.map { NSImage(cgImage: $0, size: .zero) } ?? NSWorkspace.shared.icon(forFile: url.path)
                let card = QuickResultPanel(image: image, file: url, title: "视频已保存",
                                            primary: "裁剪", primarySymbol: "scissors",
                                            secondary: "在访达显示", secondarySymbol: "folder", duration: 8)
                card.onPrimary = { [weak self] frame in self?.showTrim(url, from: frame) }
                card.onSecondary = { _ in NSWorkspace.shared.activateFileViewerSelecting([url]) }
                card.onDismiss = { [weak self] in self?.resultPanel = nil }
                self.resultPanel = card; card.present(from: source)
            }
        }
    }
    private func cleanup() {
        session?.stopRunning(); session = nil; output = nil
        if let observer = observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
    }
    func convertGIF() {
        guard !converting, let input = Panels.chooseFiles(types: ["mov", "mp4", "m4v"], multiple: false).first,
              let url = Panels.save(name: input.deletingPathExtension().lastPathComponent + ".gif", types: ["gif"]) else { return }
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
                DispatchQueue.main.async { self.converting = false; self.latest = url; NoticeCenter.shared.success("GIF 已导出（10 fps，最长边 720px）") }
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
                if self.export(asset, range: range, to: destination) { editor.close() }
                else { editor.makeKeyAndOrderFront(nil) }
            }
            editor.onDismiss = { [weak self] in self?.trimPanel = nil }
            trimPanel?.close(); resultPanel?.close()
            trimPanel = editor; editor.present(from: source)
        } catch { NoticeCenter.shared.report(error) }
    }

    @discardableResult
    func export(_ asset: AVURLAsset, range: CMTimeRange?, to destination: URL) -> Bool {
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
        exporter.exportAsynchronously {
            DispatchQueue.main.async {
                self.converting = false
                if exporter.status == .completed {
                    NoticeCenter.shared.perform {
                        if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary) }
                        else { try FileManager.default.moveItem(at: temporary, to: destination) }
                        self.latest = destination; NoticeCenter.shared.success("视频已导出")
                    }
                } else { NoticeCenter.shared.report(exporter.error ?? UserFacingError("视频导出失败。")); try? FileManager.default.removeItem(at: temporary) }
            }
        }
        return true
    }
}
