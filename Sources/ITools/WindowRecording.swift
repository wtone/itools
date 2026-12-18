import AVFoundation
import ScreenCaptureKit

protocol WindowRecordingSession: AnyObject {
    func start()
    func pause()
    func resume()
    func stop()
}

/// Owns one recording attempt. All commands, samples and completion callbacks use the recorder's serial queue.
@available(macOS 12.3, *)
final class WindowRecording: NSObject, WindowRecordingSession, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue: DispatchQueue
    private let windowID: CGWindowID
    private let pid: pid_t
    private let fps: Int
    private let showCursor: Bool
    private let audioInput: String?
    private let url: URL
    private let onStart: () -> Void
    private let onFinish: (Error?) -> Void
    private let backgroundColor = CGColor(gray: 0, alpha: 1)
    private var stream: SCStream?
    private var microphone: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInputPixelBufferAdaptor?
    private var audio: AVAssetWriterInput?
    private var lastFrame: (pixelBuffer: CVPixelBuffer, time: CMTime)?
    private var lastAudio: CMTime?
    private var origin: CMTime?
    private var pausedAt: CMTime?
    private var resumedAt = CMTime.zero
    private var pausedDuration = CMTime.zero
    private var finishing = false
    private var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }
    private var frameDuration: CMTime { CMTime(value: 1, timescale: Int32(fps)) }

    init(queue: DispatchQueue, windowID: CGWindowID, pid: pid_t, fps: Int, showCursor: Bool,
         audioInput: String?, url: URL, onStart: @escaping () -> Void, onFinish: @escaping (Error?) -> Void) {
        self.queue = queue; self.windowID = windowID; self.pid = pid
        self.fps = fps; self.showCursor = showCursor; self.audioInput = audioInput
        self.url = url; self.onStart = onStart; self.onFinish = onFinish
    }

    func start() {
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.origin == nil else { return }
            self.finish(UserFacingError("未收到窗口画面，请确认窗口可见并允许录屏。"))
        }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self else { return }
            self.queue.async {
                guard !self.finishing else { return }
                guard let content, let window = content.windows.first(where: {
                    $0.windowID == self.windowID && $0.owningApplication?.processID == self.pid
                }), !window.frame.isEmpty else {
                    self.finish(error ?? UserFacingError("所选窗口已关闭或不可见，请重新选择。"))
                    return
                }
                do { try self.capture(window, displays: content.displays) }
                catch { self.finish(error) }
            }
        }
    }

    private func capture(_ window: SCWindow, displays: [SCDisplay]) throws {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        var scale: CGFloat = 1
        if #available(macOS 14, *) {
            scale = CGFloat(filter.pointPixelScale)
            config.ignoreShadowsSingleWindow = true
            config.ignoreGlobalClipSingleWindow = true
            config.preservesAspectRatio = true
        } else if let display = displays.first(where: { $0.frame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) }),
                  let mode = CGDisplayCopyDisplayMode(display.displayID) {
            scale = CGFloat(mode.pixelWidth) / CGFloat(mode.width)
        }
        // Fit the initial Retina window into H.264's frame budget. Subsequent resizes stay on the same canvas.
        let size = window.frame.size
        scale = min(max(1, scale), 4096 / max(size.width, size.height), 2304 / min(size.width, size.height))
        config.width = max(2, Int(size.width * scale / 2) * 2)
        config.height = max(2, Int(size.height * scale / 2) * 2)
        config.scalesToFit = true
        config.minimumFrameInterval = frameDuration
        config.showsCursor = showCursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.backgroundColor = backgroundColor
        config.queueDepth = 5
        if #available(macOS 15, *) { config.showMouseClicks = showCursor }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        if let audioInput { try startMicrophone(audioInput) }
        stream.startCapture { [weak self] error in
            guard let self else { stream.stopCapture(completionHandler: nil); return }
            self.queue.async {
                if let error { self.finish(error) }
                else if self.finishing { stream.stopCapture(completionHandler: nil) }
            }
        }
        if #unavailable(macOS 15.2) { checkWindow() }
    }

    // Older systems do not send streamDidBecomeInactive when the window closes.
    private func checkWindow() {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.finishing else { return }
            let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, self.windowID) as? [[String: Any]]
            if let list, list.first?[kCGWindowOwnerPID as String] as? pid_t != self.pid {
                self.finish(UserFacingError("录制窗口已关闭。"))
            } else { self.checkWindow() }
        }
    }

    private func startMicrophone(_ id: String) throws {
        let device = id.isEmpty ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: id)
        guard let device, device.hasMediaType(.audio), device.isConnected,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw UserFacingError("所选音频设备不可用，请检查设备和麦克风权限。")
        }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input) else { throw UserFacingError("无法使用所选音频输入。") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw UserFacingError("无法接收麦克风音频。") }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        guard let settings = output.recommendedAudioSettingsForAssetWriter(writingTo: .mov) else {
            throw UserFacingError("所选设备不支持当前音频格式。")
        }
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        audio?.expectsMediaDataInRealTime = true
        microphone = session
        for (name, source) in [(Notification.Name.AVCaptureSessionRuntimeError, session as AnyObject),
                               (AVCaptureDevice.wasDisconnectedNotification, device as AnyObject)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: source, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.finish(UserFacingError("所选音频输入已中断。")) }
            })
        }
        session.startRunning()
        guard session.isRunning else { throw UserFacingError("无法启动音频输入。") }
    }

    private func openMovie(_ image: CVPixelBuffer) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: CVPixelBufferGetWidth(image),
            AVVideoHeightKey: CVPixelBufferGetHeight(image),
            AVVideoCompressionPropertiesKey: [AVVideoExpectedSourceFrameRateKey: fps, AVVideoAllowFrameReorderingKey: false]
        ])
        input.expectsMediaDataInRealTime = true
        video = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw UserFacingError("无法写入窗口视频。") }
        writer.add(input)
        if let audio {
            guard writer.canAdd(audio) else { throw UserFacingError("无法添加音轨。") }
            writer.add(audio)
        }
        guard writer.startWriting() else { throw writer.error ?? UserFacingError("无法创建录制文件。") }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !finishing, type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        if status == .stopped { finish(UserFacingError("窗口画面已中断。")); return }
        guard pausedAt == nil, status == .complete || status == .started, let image = sampleBuffer.imageBuffer else { return }
        var timestamp = sampleBuffer.presentationTimeStamp
        if #available(macOS 13, *), let clock = stream.synchronizationClock {
            timestamp = CMSyncConvertTime(timestamp, from: clock, to: CMClockGetHostTimeClock())
        }
        guard timestamp.isNumeric, timestamp >= resumedAt else { return }
        if writer == nil {
            do { try openMovie(image) } catch { finish(error); return }
        }
        guard let video, let writer else { return }
        if writer.status == .failed { finish(writer.error); return }
        let time = timestamp - (origin ?? timestamp) - pausedDuration
        guard video.assetWriterInput.isReadyForMoreMediaData, lastFrame.map({ time > $0.time }) ?? true else { return }
        guard video.append(image, withPresentationTime: time) else {
            finish(writer.error ?? UserFacingError("写入窗口画面失败。")); return
        }
        lastFrame = (image, time)
        if origin == nil { origin = timestamp; onStart() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !finishing, pausedAt == nil, let origin, let audio, audio.isReadyForMoreMediaData,
              let clock = microphone?.synchronizationClock, sampleBuffer.isValid else { return }
        let timestamp = CMSyncConvertTime(sampleBuffer.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock())
        let time = timestamp - origin - pausedDuration
        guard timestamp.isNumeric, timestamp >= resumedAt, time >= .zero, lastAudio.map({ time > $0 }) ?? true else { return }
        do {
            var timing = try sampleBuffer.sampleTimingInfo(at: 0)
            timing.presentationTimeStamp = time
            timing.decodeTimeStamp = .invalid
            let retimed = try CMSampleBuffer(copying: sampleBuffer, withNewTiming: [timing])
            guard audio.append(retimed) else { throw writer?.error ?? UserFacingError("写入音频失败。") }
            lastAudio = time
        } catch { queue.async { self.finish(error) } }
    }

    func pause() {
        guard !finishing, origin != nil, pausedAt == nil else { return }
        pausedAt = now
    }

    func resume() {
        guard !finishing, let pausedAt else { return }
        resumedAt = now
        pausedDuration = pausedDuration + (resumedAt - pausedAt)
        self.pausedAt = nil
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.finish(error) }
    }

    @available(macOS 15.2, *)
    func streamDidBecomeInactive(_ stream: SCStream) {
        queue.async { self.finish(UserFacingError("录制窗口已关闭。")) }
    }

    func stop() { finish(nil) }

    private func finish(_ error: Error?) {
        guard !finishing else { return }
        finishing = true
        let end = pausedAt ?? now
        stream?.stopCapture(completionHandler: nil); stream = nil
        observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll()
        microphone?.stopRunning(); microphone = nil
        guard let writer, writer.status == .writing, let video, let origin, let lastFrame else {
            if writer?.status == .writing { writer?.cancelWriting() }
            onFinish(error ?? writer?.error ?? UserFacingError("窗口录制没有生成可用画面。"))
            return
        }
        // Static windows can stop sending frames. Hold the last picture until the actual stop, excluding pauses.
        let duration = max(end - origin - pausedDuration, lastFrame.time + frameDuration)
        var issue = error
        if duration > lastFrame.time + frameDuration, video.assetWriterInput.isReadyForMoreMediaData,
           !video.append(lastFrame.pixelBuffer, withPresentationTime: duration) {
            issue = writer.error ?? UserFacingError("无法写入窗口的最后一帧。")
        }
        guard writer.status == .writing else { onFinish(writer.error ?? issue ?? UserFacingError("窗口视频写入失败。")); return }
        if audio != nil, lastAudio == nil, issue == nil { issue = UserFacingError("未收到所选设备的音频。") }
        writer.endSession(atSourceTime: duration)
        writer.finishWriting { [queue, onFinish, issue] in
            queue.async { onFinish(writer.status == .completed ? issue : writer.error ?? UserFacingError("窗口视频写入失败。")) }
        }
    }
}
