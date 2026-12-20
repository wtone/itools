import AppKit
import AVFoundation
import AVKit
import SwiftUI
import Carbon.HIToolbox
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
    private let clock = NSTextField(labelWithString: "")
    private let length = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let accent = InterfaceStyle.actionBlue
    private let muted = NSColor(srgbRed: 0.32, green: 0.39, blue: 0.45, alpha: 1)
    private var playbackObserver: NSKeyValueObservation?
    private var timeObserver: Any?
    private var exportOverlay: NSView?
    private var activeExport: AVAssetExportSession?
    private(set) var cancelledExport = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(url: URL) throws {
        let movie = AVURLAsset(url: url)
        let duration = movie.duration.seconds
        guard duration.isFinite, duration > 0, let track = movie.tracks(withMediaType: .video).first else {
            throw UserFacingError("无法读取视频，请确认文件仍存在且可播放。")
        }
        asset = movie
        player = AVPlayer(playerItem: AVPlayerItem(asset: movie))
        timeline = RecordingTimeline(asset: movie, duration: duration, fps: Double(track.nominalFrameRate))
        let size = CGSize(width: 800, height: 690)
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "裁剪视频"
        isOpaque = false; isReleasedWhenClosed = false; backgroundColor = .clear; hasShadow = true
        isMovableByWindowBackground = true; animationBehavior = .none; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        level = .floating; sharingType = .none; appearance = NSAppearance(named: .aqua)
        minSize = CGSize(width: 640, height: 424)
        installContent(size)
        timeline.onChange = { [weak self] time in self?.seek(time) }
        playbackObserver = player.observe(\.rate) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updatePlayback() }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            guard let self, self.player.rate > 0, time.seconds.isFinite else { return }
            self.updateClock(time.seconds)
        }
        resetSelection()
    }

    private func installContent(_ size: CGSize) {
        let body = NSView(frame: CGRect(origin: .zero, size: size))
        body.wantsLayer = true; body.layer?.cornerRadius = 18; body.layer?.backgroundColor = NSColor.white.cgColor
        body.layer?.cornerCurve = .continuous; body.layer?.masksToBounds = true; contentView = body
        let width = size.width, height = size.height
        func add(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ mask: NSView.AutoresizingMask = [.maxXMargin, .maxYMargin]) {
            view.frame = CGRect(x: x, y: y, width: w, height: h)
            view.autoresizingMask = mask
            body.addSubview(view)
        }
        func button(_ title: String, _ symbol: String?, _ help: String, _ action: Selector,
                    primary: Bool = false, control: NSButton = NSButton()) -> NSButton {
            control.title = title
            control.target = self; control.action = action; control.isBordered = false
            control.font = .systemFont(ofSize: 13, weight: .semibold); control.toolTip = help
            if let symbol {
                control.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                control.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
                control.imageHugsTitle = true
            }
            control.setAccessibilityLabel(title.isEmpty ? help : title)
            control.contentTintColor = primary ? .white : accent
            control.wantsLayer = true; control.layer?.cornerRadius = 9
            control.layer?.backgroundColor = (primary ? accent : accent.withAlphaComponent(0.075)).cgColor
            return control
        }
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 17, weight: .semibold)
        add(name, 18, height - 41, 76, 24, [.maxXMargin, .minYMargin])
        let file = NSTextField(labelWithString: asset.url.lastPathComponent)
        file.font = .systemFont(ofSize: 13); file.textColor = muted; file.lineBreakMode = .byTruncatingMiddle
        add(file, 104, height - 40, width - 174, 20, [.width, .minYMargin])
        let closeButton = button("", "xmark", "关闭裁剪窗口（Esc）", #selector(close))
        closeButton.contentTintColor = muted; closeButton.layer?.cornerRadius = 15
        closeButton.layer?.backgroundColor = muted.withAlphaComponent(0.08).cgColor
        add(closeButton, width - 50, height - 44, 30, 30, [.minXMargin, .minYMargin])

        let video = AVPlayerView()
        video.player = player; video.controlsStyle = .none; video.videoGravity = .resizeAspect
        video.wantsLayer = true; video.layer?.backgroundColor = NSColor(white: 0.07, alpha: 1).cgColor
        video.layer?.cornerRadius = 12; video.layer?.masksToBounds = true
        add(video, 20, 204, width - 40, height - 262, [.width, .height])

        add(button("", "play.fill", "播放选段（空格）", #selector(preview), primary: true, control: play), 20, 159, 36, 36)
        play.layer?.cornerRadius = 18
        add(button("", "backward.end.fill", "向左微调播放头（←，按标称帧率移动）", #selector(previousFrame)), 66, 162, 32, 30)
        add(button("", "forward.end.fill", "向右微调播放头（→，按标称帧率移动）", #selector(nextFrame)), 104, 162, 32, 30)
        clock.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        add(clock, 146, 166, 223, 21)
        length.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        length.alignment = .right; length.textColor = accent
        add(length, width - 265, 166, 150, 21, [.minXMargin, .maxYMargin])
        add(button("重置", "arrow.counterclockwise", "恢复整段视频", #selector(resetSelection)),
            width - 100, 162, 80, 30, [.minXMargin, .maxYMargin])

        timeline.wantsLayer = true; timeline.layer?.cornerRadius = 8; timeline.layer?.masksToBounds = true
        add(timeline, 20, 90, width - 40, 60, [.width, .maxYMargin])
        initialFirstResponder = timeline
        for (index, field) in [start, end].enumerated() {
            let x = 20 + CGFloat(index) * 212
            let caption = index == 0 ? "起点" : "终点"
            let key = index == 0 ? "I" : "O"
            let mark = button("设" + caption + "  " + key, nil, "将播放头设为" + caption + "（" + key + "）",
                              index == 0 ? #selector(markStart) : #selector(markEnd))
            add(mark, x, 43, 82, 30)
            field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            field.alignment = .center; field.bezelStyle = .roundedBezel
            field.target = self; field.action = #selector(updateFields)
            field.setAccessibilityLabel(caption + "秒数")
            add(field, x + 88, 45, 90, 26)
            let unit = NSTextField(labelWithString: "秒")
            unit.textColor = muted
            add(unit, x + 180, 47, 22, 21)
        }
        hint.font = .systemFont(ofSize: 12)
        add(hint, 18, 11, width - 36, 20, [.width, .maxYMargin])
        add(button("导出副本…", "square.and.arrow.up", "导出选段为 MP4，保留原视频", #selector(export), primary: true),
            width - 150, 39, 130, 38, [.minXMargin, .maxYMargin])
    }

    func present(from source: CGRect?) {
        let point = source.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame.insetBy(dx: 12, dy: 12) else { close(); return }
        let size = CGSize(width: min(frame.width, visible.width), height: min(frame.height, visible.height))
        let target = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                            width: size.width, height: size.height).integral
        let animate = source != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        setFrame(animate ? target.offsetBy(dx: 0, dy: -16) : target, display: false)
        alphaValue = animate ? 0 : 1
        makeKeyAndOrderFront(nil)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().setFrame(target, display: true); animator().alphaValue = 1
            }
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if activeExport != nil, event.type == .keyDown {
            if event.keyCode == kVK_Escape { cancelExport() }
            return
        }
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           !(firstResponder is NSTextView) {
            switch Int(event.keyCode) {
            case kVK_LeftArrow: previousFrame(); return
            case kVK_RightArrow: nextFrame(); return
            case kVK_Space: if !event.isARepeat { preview() }; return
            case kVK_ANSI_I: if !event.isARepeat { markStart() }; return
            case kVK_ANSI_O: if !event.isARepeat { markEnd() }; return
            case kVK_Escape: close(); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { close() }
    override func close() {
        if activeExport != nil { cancelExport(); return }
        player.pause(); playbackObserver = nil; timeline.generator.cancelAllCGImageGeneration()
        if let observer = timeObserver { player.removeTimeObserver(observer); timeObserver = nil }
        super.close(); onDismiss?(); onDismiss = nil; onExport = nil
    }

    func showExport(_ session: AVAssetExportSession, to destination: URL) {
        guard let contentView else { return }
        activeExport = session; cancelledExport = false
        makeFirstResponder(nil)
        let overlay = NSHostingView(rootView: TrimProgress(session: session, name: destination.lastPathComponent) { [weak self] in
            self?.cancelExport()
        })
        overlay.frame = CGRect(x: 0, y: 0, width: contentView.bounds.width, height: 204)
        overlay.autoresizingMask = [.width, .maxYMargin]
        contentView.addSubview(overlay)
        exportOverlay = overlay
        makeKeyAndOrderFront(nil)
    }

    func cancelExport() {
        guard let activeExport, !cancelledExport else { return }
        cancelledExport = true
        activeExport.cancelExport()
    }

    func endExport() {
        activeExport = nil
        exportOverlay?.removeFromSuperview(); exportOverlay = nil
        makeFirstResponder(timeline)
        if cancelledExport { hint.stringValue = "已取消导出，选段已保留。" }
    }

    private func updatePlayback() {
        let paused = player.rate == 0
        play.image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
        play.toolTip = paused ? "播放选段（空格）" : "暂停（空格）"
        play.setAccessibilityLabel(play.toolTip)
        let current = player.currentTime().seconds
        if paused, current.isFinite, player.currentItem?.forwardPlaybackEndTime.isValid == true {
            updateClock(current)
        }
    }

    private func updateClock(_ seconds: Double) {
        timeline.playhead = max(0, min(seconds, timeline.duration))
        clock.stringValue = Self.timecode(timeline.playhead) + "  /  " + Self.timecode(timeline.duration)
    }

    private static func timecode(_ seconds: Double) -> String {
        let ms = Int((seconds * 1000).rounded())
        let hours = ms >= 3_600_000 ? String(format: "%02d:", ms / 3_600_000) : ""
        return hours + String(format: "%02d:%02d.%03d", ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    private func showHint(_ error: String? = nil) {
        hint.textColor = error == nil ? muted : .systemRed
        hint.stringValue = error ?? "拖动两端选段，点击定位，空格预览。← → 按标称帧率微调，30 fps 时每次约 0.033 秒。导出保留原片。"
    }

    private func seek(_ seconds: Double) {
        player.pause(); player.currentItem?.forwardPlaybackEndTime = .invalid
        updateClock(seconds)
        let target = min(timeline.playhead, max(0, timeline.duration - 0.001))
        player.seek(to: timeline.time(target), toleranceBefore: .zero, toleranceAfter: .zero)
        start.stringValue = String(format: "%.3f", timeline.lower)
        end.stringValue = String(format: "%.3f", timeline.upper)
        length.stringValue = "已选  " + Self.timecode(timeline.upper - timeline.lower)
        showHint()
    }

    @objc func resetSelection() {
        timeline.lower = 0; timeline.upper = timeline.duration; seek(0)
    }
    @objc private func previousFrame() { timeline.step(by: -1) }
    @objc private func nextFrame() { timeline.step(by: 1) }
    @objc private func markStart() {
        guard timeline.playhead < timeline.upper else { showHint("请将播放头移到终点之前。"); return }
        timeline.lower = timeline.playhead; seek(timeline.lower)
    }
    @objc private func markEnd() {
        guard timeline.playhead > timeline.lower else { showHint("请将播放头移到起点之后。"); return }
        timeline.upper = timeline.playhead; seek(timeline.upper)
    }

    @discardableResult private func applyFields() -> Bool {
        // Preserve frame precision when a displayed, millisecond-rounded value was not edited.
        func input(_ field: NSTextField, exact: Double) -> String {
            let value = field.currentEditor()?.string ?? field.stringValue
            return value == String(format: "%.3f", exact) ? String(exact) : value
        }
        do {
            let range = try VideoTrimRange.validate(start: input(start, exact: timeline.lower),
                                                    end: input(end, exact: timeline.upper), duration: timeline.duration)
            if range.lowerBound != timeline.lower || range.upperBound != timeline.upper {
                let position = range.lowerBound != timeline.lower ? range.lowerBound : range.upperBound
                timeline.lower = range.lowerBound; timeline.upper = range.upperBound; seek(position)
            }
            showHint()
            return true
        } catch { showHint(error.localizedDescription); return false }
    }
    @objc private func updateFields() {
        if applyFields() { makeFirstResponder(timeline) }
    }
    @objc func preview() {
        if player.rate > 0 { player.pause(); return }
        guard applyFields() else { return }
        if timeline.playhead < timeline.lower || timeline.playhead >= timeline.upper - 0.00001 {
            seek(timeline.lower)
        }
        player.currentItem?.forwardPlaybackEndTime = timeline.time(timeline.upper)
        player.play()
    }
    @objc func export() {
        player.pause()
        guard applyFields() else { return }
        let range = CMTimeRange(start: timeline.time(timeline.lower), end: timeline.time(timeline.upper))
        guard range.duration > .zero else { showHint("所选时段太短，请扩大选段。"); return }
        onExport?(asset, range)
    }
}

private struct TrimProgress: View {
    let session: AVAssetExportSession
    let name: String
    let cancel: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let progress = Double(session.progress)
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("正在导出 MP4").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Text(progress, format: .percent).monospacedDigit()
                }
                ProgressView(value: progress).tint(Color(InterfaceStyle.actionBlue))
                HStack {
                    Text(name).lineLimit(1).truncationMode(.middle).foregroundColor(.secondary)
                    Spacer()
                    Button("取消导出", action: cancel)
                }
            }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white)
        }.environment(\.colorScheme, .light)
    }
}

final class RecordingTimeline: NSView {
    let generator: AVAssetImageGenerator
    let duration: Double
    private let frameDuration: Double
    var lower: Double = 0 { didSet { invalidateHandles() } }
    var upper: Double { didSet { invalidateHandles() } }
    fileprivate(set) var playhead: Double = 0 { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    private enum Drag { case start, end, scrub }
    private var drag: Drag?
    private var handleOffset: CGFloat = 0
    private var thumbnails = [Int: CGImage]()
    private let count = 12
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(asset: AVAsset, duration: Double, fps: Double = 30) {
        self.duration = duration; upper = duration
        frameDuration = fps.isFinite && fps > 0 ? 1 / fps : 1 / 30
        generator = AVAssetImageGenerator(asset: asset)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("视频播放位置")
        setAccessibilityMinValue(0); setAccessibilityMaxValue(duration)
        generator.appliesPreferredTrackTransform = true; generator.maximumSize = CGSize(width: 220, height: 128)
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
    override func accessibilityValue() -> Any? { playhead }
    override func accessibilityPerformIncrement() -> Bool { step(by: 1); return true }
    override func accessibilityPerformDecrement() -> Bool { step(by: -1); return true }
    func step(by frames: Double) { onChange?(max(0, min(duration, playhead + frames * frameDuration))) }
    func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60000) }
    private func position(_ time: Double) -> CGFloat { 6 + (bounds.width - 12) * time / duration }
    private func invalidateHandles() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        let highlight = InterfaceStyle.selectionBlue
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
        NSColor.black.withAlphaComponent(0.62).setFill()
        CGRect(x: 0, y: 0, width: left, height: bounds.height).fill()
        CGRect(x: right, y: 0, width: bounds.maxX-right, height: bounds.height).fill()
        highlight.setStroke()
        let border = NSBezierPath(rect: CGRect(x: left, y: 1.5, width: right - left, height: bounds.height - 3))
        border.lineWidth = 3; border.stroke()
        for x in [left, right] {
            highlight.setFill()
            NSBezierPath(roundedRect: CGRect(x: x - 6, y: 0, width: 12, height: bounds.height), xRadius: 5, yRadius: 5).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: CGRect(x: x - 1, y: bounds.midY - 9, width: 2, height: 18), xRadius: 1, yRadius: 1).fill()
        }
        let x = position(playhead)
        NSColor.black.withAlphaComponent(0.48).setFill()
        CGRect(x: x - 2, y: 0, width: 4, height: bounds.height).fill()
        NSColor.white.setFill()
        CGRect(x: x - 1, y: 0, width: 2, height: bounds.height).fill()
        let head = NSBezierPath()
        head.move(to: CGPoint(x: x - 5, y: bounds.maxY))
        head.line(to: CGPoint(x: x + 5, y: bounds.maxY))
        head.line(to: CGPoint(x: x, y: bounds.maxY - 7)); head.close(); head.fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
        for x in [position(lower), position(upper)] {
            addCursorRect(CGRect(x: x - 9, y: 0, width: 18, height: bounds.height).intersection(bounds), cursor: .resizeLeftRight)
        }
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let x = convert(event.locationInWindow, from: nil).x
        let left = position(lower), right = position(upper)
        if min(abs(x - left), abs(x - right)) <= 9 {
            drag = x < (left + right) / 2 ? .start : .end
            handleOffset = x - (drag == .start ? left : right)
            onChange?(drag == .start ? lower : upper)
        } else {
            drag = .scrub; handleOffset = 0
            mouseDragged(with: event)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag, bounds.width > 12 else { return }
        let x = convert(event.locationInWindow, from: nil).x - handleOffset
        let seconds = min(1, max(0, (x - 6) / (bounds.width - 12))) * duration
        switch drag {
        case .start:
            lower = max(0, min(upper - frameDuration, seconds)); onChange?(lower)
        case .end:
            upper = min(duration, max(lower + frameDuration, seconds)); onChange?(upper)
        case .scrub:
            onChange?(seconds)
        }
    }
    override func mouseUp(with event: NSEvent) { drag = nil }
}
