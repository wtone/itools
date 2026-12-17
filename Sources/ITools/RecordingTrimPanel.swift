import AppKit
import AVFoundation
import AVKit
import IToolsCore

final class RecordingTrimPanel: NSPanel {
    var onExport: ((AVURLAsset, CMTimeRange) -> Void)?
    var onDismiss: (() -> Void)?
    let asset: AVURLAsset
    let timeline: RecordingTimeline
    private let player: AVPlayer
    private let play = NSButton()
    private let start = NSTextField()
    private let end = NSTextField()
    private let length = NSTextField(labelWithString: "")
    private var playbackObserver: NSKeyValueObservation?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(url: URL) throws {
        let movie = AVURLAsset(url: url)
        let duration = movie.duration.seconds
        guard duration.isFinite, duration > 0, !movie.tracks(withMediaType: .video).isEmpty else {
            throw UserFacingError("无法读取视频，请确认文件仍存在且可播放。")
        }
        asset = movie
        player = AVPlayer(playerItem: AVPlayerItem(asset: movie))
        timeline = RecordingTimeline(asset: movie, duration: duration)
        let size = CGSize(width: 512, height: 416)
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; isReleasedWhenClosed = false; backgroundColor = .clear; hasShadow = true
        isMovableByWindowBackground = true; animationBehavior = .none; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        level = .floating; sharingType = .none; appearance = NSAppearance(named: .aqua)
        let body = NSView(frame: CGRect(origin: .zero, size: size))
        body.wantsLayer = true; body.layer?.cornerRadius = 16; body.layer?.backgroundColor = NSColor.white.cgColor
        body.layer?.masksToBounds = true; contentView = body
        let title = NSTextField(labelWithString: "裁剪副本  ·  " + url.lastPathComponent)
        title.lineBreakMode = .byTruncatingMiddle; title.font = .systemFont(ofSize: 13, weight: .medium)
        title.frame = CGRect(x: 16, y: 384, width: 430, height: 22); body.addSubview(title)
        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")!,
                                   target: self, action: #selector(close))
        closeButton.isBordered = false; closeButton.frame = CGRect(x: 462, y: 380, width: 34, height: 30)
        body.addSubview(closeButton)
        let video = AVPlayerView(frame: CGRect(x: 16, y: 157, width: 480, height: 218))
        video.player = player; video.controlsStyle = .none; video.videoGravity = .resizeAspect
        body.addSubview(video)
        timeline.frame = CGRect(x: 16, y: 97, width: 480, height: 50)
        timeline.onChange = { [weak self] time in self?.sync(seek: time) }
        body.addSubview(timeline)
        for (index, field) in [start, end].enumerated() {
            let x = 18 + CGFloat(index) * 138
            let caption = NSTextField(labelWithString: index == 0 ? "起点" : "终点")
            caption.frame = CGRect(x: x, y: 63, width: 35, height: 20); body.addSubview(caption)
            field.frame = CGRect(x: x + 36, y: 62, width: 85, height: 24)
            field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            field.bezelStyle = .roundedBezel; field.target = self; field.action = #selector(updateFields)
            field.setAccessibilityLabel(caption.stringValue + "秒数")
            body.addSubview(field)
        }
        length.alignment = .right; length.frame = CGRect(x: 293, y: 63, width: 202, height: 20); body.addSubview(length)
        play.title = "播放选段"; play.target = self; play.action = #selector(preview)
        play.frame = CGRect(x: 10, y: 10, width: 100, height: 34); play.bezelStyle = .rounded
        body.addSubview(play)
        let hint = NSTextField(labelWithString: "拖动两端或输入秒数，保留原片")
        hint.font = .systemFont(ofSize: 12); hint.textColor = .secondaryLabelColor
        hint.frame = CGRect(x: 121, y: 16, width: 260, height: 22); body.addSubview(hint)
        let save = NSButton(title: "导出副本…", target: self, action: #selector(export))
        save.frame = CGRect(x: 385, y: 10, width: 117, height: 34)
        save.bezelStyle = .rounded; save.bezelColor = .systemTeal; body.addSubview(save)
        playbackObserver = player.observe(\.rate) { [weak self] player, _ in
            DispatchQueue.main.async { self?.play.title = player.rate > 0 ? "暂停" : "播放选段" }
        }
        sync(seek: 0)
    }

    func present(from source: CGRect?) {
        let point = source.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame.insetBy(dx: 12, dy: 12) else { close(); return }
        let size = frame.size
        let target = CGRect(x: max(visible.minX, min(point.x - size.width / 2, visible.maxX - size.width)),
                            y: max(visible.minY, min(point.y - size.height / 2, visible.maxY - size.height)),
                            width: size.width, height: size.height)
        let animate = source != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        setFrame(animate ? source! : target, display: false)
        alphaValue = animate ? 0 : 1
        makeKeyAndOrderFront(nil)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(target, display: true); animator().alphaValue = 1
            }
        }
    }
    override func cancelOperation(_ sender: Any?) { close() }
    override func close() {
        player.pause(); playbackObserver = nil; timeline.generator.cancelAllCGImageGeneration()
        super.close(); onDismiss?(); onDismiss = nil; onExport = nil
    }
    private func sync(seek seconds: Double) {
        player.pause(); player.currentItem?.forwardPlaybackEndTime = .invalid
        player.seek(to: timeline.time(min(seconds, max(0, timeline.duration - 0.001))), toleranceBefore: .zero, toleranceAfter: .zero)
        start.stringValue = String(timeline.lower)
        end.stringValue = String(timeline.upper)
        length.stringValue = String(format: "保留 %.2f 秒", timeline.upper - timeline.lower)
    }
    @discardableResult private func applyFields() -> Bool {
        do {
            let range = try VideoTrimRange.validate(start: start.stringValue, end: end.stringValue, duration: timeline.duration)
            if range.lowerBound != timeline.lower || range.upperBound != timeline.upper {
                let seek = range.lowerBound != timeline.lower ? range.lowerBound : range.upperBound
                timeline.lower = range.lowerBound; timeline.upper = range.upperBound; sync(seek: seek)
            }
            return true
        } catch { NoticeCenter.shared.report(error); return false }
    }
    @objc private func updateFields() { _ = applyFields() }
    @objc func preview() {
        if player.rate > 0 { player.pause(); return }
        guard applyFields() else { return }
        player.currentItem?.forwardPlaybackEndTime = timeline.time(timeline.upper)
        player.seek(to: timeline.time(timeline.lower), toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }
    @objc func export() {
        player.pause()
        guard applyFields() else { return }
        let range = CMTimeRange(start: timeline.time(timeline.lower), end: timeline.time(timeline.upper))
        guard range.duration > .zero else { NoticeCenter.shared.report(UserFacingError("所选时段太短，请扩大选段。")); return }
        onExport?(asset, range)
    }
}

final class RecordingTimeline: NSView {
    let generator: AVAssetImageGenerator
    let duration: Double
    var lower: Double = 0 { didSet { needsDisplay = true } }
    var upper: Double { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    private var movingStart = true
    private var thumbnails = [Int: CGImage]()
    private let count = 10
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(asset: AVAsset, duration: Double) {
        self.duration = duration; upper = duration
        generator = AVAssetImageGenerator(asset: asset)
        super.init(frame: .zero)
        generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width: 160, height: 100)
        let times = (0..<count).map { NSValue(time: time(duration * (Double($0) + 0.5) / Double(count))) }
        generator.generateCGImagesAsynchronously(forTimes: times) { [weak self] requested, image, _, _, _ in
            guard let image else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.thumbnails[Int(requested.seconds / self.duration * Double(self.count))] = image
                self.needsDisplay = true
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60000) }
    private func position(_ time: Double) -> CGFloat { 6 + (bounds.width - 12) * time / duration }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.12, alpha: 1).setFill(); bounds.fill()
        let width = bounds.width / CGFloat(count)
        for (idx, image) in thumbnails {
            let box = CGRect(x: CGFloat(idx) * width, y: 0, width: width, height: bounds.height)
            let scale = max(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
            let crop = CGRect(x: (CGFloat(image.width) - box.width / scale) / 2, y: (CGFloat(image.height) - box.height / scale) / 2,
                              width: box.width / scale, height: box.height / scale)
            if let clipped = image.cropping(to: crop) { NSGraphicsContext.current?.cgContext.draw(clipped, in: box) }
        }
        let left = position(lower), right = position(upper)
        NSColor.black.withAlphaComponent(0.55).setFill()
        CGRect(x: 0, y: 0, width: left, height: bounds.height).fill()
        CGRect(x: right, y: 0, width: bounds.maxX-right, height: bounds.height).fill()
        CaptureStyle.selection.setStroke()
        let border = NSBezierPath(rect: CGRect(x: left, y: 1, width: right - left, height: bounds.height - 2))
        border.lineWidth = 2; border.stroke()
        for x in [left, right] {
            CaptureStyle.selection.setFill()
            NSBezierPath(roundedRect: CGRect(x: x - 6, y: 0, width: 12, height: bounds.height), xRadius: 4, yRadius: 4).fill()
            NSColor.white.setFill(); CGRect(x: x - 1, y: bounds.midY - 7, width: 2, height: 14).fill()
        }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        movingStart = x < (position(lower) + position(upper)) / 2
        mouseDragged(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        let seconds = ((x - 6) / (bounds.width - 12) * duration * 1000).rounded() / 1000
        let gap = min(0.05, duration)
        if movingStart { lower = max(0, min(upper - gap, seconds)) }
        else { upper = min(duration, max(lower + gap, seconds)) }
        onChange?(movingStart ? lower : upper)
    }
}
