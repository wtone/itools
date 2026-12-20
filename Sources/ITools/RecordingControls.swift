import AppKit
import AVFoundation
import SwiftUI
import IToolsCore

final class RecordingControls: NSObject, ObservableObject {
    static let setupSize = CGSize(width: 464, height: 164)
    static let barSize = CGSize(width: 330, height: 54)
    @Published private(set) var remaining: Int?
    @Published private(set) var commandHint: String?
    private var hideHint: DispatchWorkItem?
    @Published private(set) var confirming = false
    @Published private(set) var region: CGRect?
    private(set) var panel: NSPanel?
    private(set) var status: NSStatusItem?
    private var mask: NSPanel?
    private var countdown: Timer?
    private var keyMonitor: Any?
    private var setupFrame: CGRect?
    private var display: CaptureDisplayGeometry?
    private weak var hiddenMain: NSWindow?
    private weak var service: RecordingService?
    private var confirm: (() -> Void)?
    private var begin: ((CGRect?) -> Void)?
    private var pauseItem: NSMenuItem?

    static func barFrame(around rect: CGRect, visible: CGRect, size: CGSize) -> CGRect? {
        let gap: CGFloat = 14
        guard visible.width >= size.width, visible.height >= size.height else { return nil }
        let x = max(visible.minX, min(rect.midX - size.width / 2, visible.maxX - size.width))
        let y = max(visible.minY, min(rect.midY - size.height / 2, visible.maxY - size.height))
        let origins = [
            CGPoint(x: x, y: rect.minY - gap - size.height),
            CGPoint(x: x, y: rect.maxY + gap),
            CGPoint(x: rect.maxX + gap, y: y),
            CGPoint(x: rect.minX - gap - size.width, y: y)
        ]
        return origins.map { CGRect(origin: $0, size: size) }.first { visible.contains($0) }
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.captureGeometry?.id == display?.id }
            ?? (service?.windowSource != nil ? NSScreen.main : nil)
    }
    private var area: CGRect? { region.flatMap { display?.globalPoints(from: $0) } }

    fileprivate var sourceTitle: String {
        if let service, service.mode == .audio { return service.sourceTitle }
        if let source = service?.windowSource { return source.title }
        if let region { return "区域 · \(Int(region.width)) × \(Int(region.height))" }
        guard let screen, let index = NSScreen.screens.firstIndex(of: screen) else { return "整个屏幕" }
        let label = display?.id == CGMainDisplayID() ? "主屏幕" : "屏幕 \(index + 1)"
        return label + " · " + screen.localizedName
    }

    // An isolated window can never contain our toolbar. For screen pixels, require a clear gap.
    private func floatingFrame(size: CGSize, visible: CGRect) -> CGRect? {
        if let window = service?.windowSource {
            guard visible.width >= size.width, visible.height >= size.height else { return nil }
            return Self.barFrame(around: window.frame, visible: visible, size: size)
                ?? CGRect(x: visible.midX - size.width / 2, y: min(visible.minY + 24, visible.maxY - size.height),
                          width: size.width, height: size.height)
        }
        return area.flatMap { Self.barFrame(around: $0, visible: visible, size: size) }
    }

    fileprivate var hasFloatingBar: Bool {
        guard let screen else { return false }
        return floatingFrame(size: Self.barSize, visible: screen.visibleFrame) != nil
    }

    func present(_ service: RecordingService, display: CaptureDisplayGeometry, region: CGRect?,
                 confirm: @escaping () -> Void, begin: @escaping (CGRect?) -> Void) {
        self.service = service; self.display = display; self.region = region
        self.confirm = confirm; self.begin = begin
        if let main = NSApp.windows.first(where: { $0.identifier == AppDelegate.mainWindowID }),
           main.isVisible, main.frame.intersects(area ?? display.frame) {
            hiddenMain = main; main.orderOut(nil)
        }
        if let area {
            let window = NSPanel(contentRect: display.frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
            window.isOpaque = false; window.hasShadow = false; window.backgroundColor = .clear
            window.animationBehavior = .none
            window.level = .floating; window.sharingType = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
            let view = CaptureRegionMaskView(frame: CGRect(origin: .zero, size: display.frame.size))
            view.borderColor = CaptureStyle.selection
            view.clearRegion = display.localPoints(fromGlobal: area)
            window.contentView = view; window.orderFrontRegardless(); mask = window
        }
        let ready = FloatingToolPanel(title: "录制准备")
        ready.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        ready.sharingType = .none; ready.isMovableByWindowBackground = false
        ready.animationBehavior = .none; ready.styleMask.remove(.closable)
        refreshInput()
        ready.contentView = NSHostingView(rootView: RecordingSetup(service: service, controls: self, audio: service.audioPreview))
        panel = ready; positionReady()
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ready.alphaValue = animate ? 0 : 1
        ready.makeKeyAndOrderFront(nil)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                ready.animator().alphaValue = 1
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            switch event.keyCode {
            case 53: self.service?.stop()
            case 13 where event.modifierFlags.contains(.command): self.service?.stop()
            case 36, 76: if !event.isARepeat { self.advance() }
            case 123...126:
                guard !self.confirming, self.region != nil else { return event }
                self.adjust(event)
            default: return event
            }
            return nil
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(inputsChanged), name: name, object: nil)
        }
    }

    @objc private func inputsChanged(_ note: Notification) {
        guard let device = note.object as? AVCaptureDevice, device.hasMediaType(.audio) else { return }
        DispatchQueue.main.async { [weak self] in self?.refreshInput() }
    }

    func refreshInput() {
        guard let service, confirm != nil else { return }
        service.audioPreview.prepare(enabled: service.microphone, id: service.deviceID,
                                     devices: service.microphone ? service.audioDevices : [])
    }

    @objc private func displaysChanged() {
        guard let service, let display else { return }
        if service.windowSource == nil, screen?.captureGeometry != display {
            service.stop()
        } else if service.state == .preparing {
            positionReady()
        } else if let panel, let screen,
                  !screen.visibleFrame.contains(panel.frame) || area?.intersects(panel.frame) == true {
            if let frame = floatingFrame(size: Self.barSize, visible: screen.visibleFrame) {
                panel.setFrame(frame, display: true)
            } else {
                panel.close(); self.panel = nil; showStatus()
            }
        }
    }

    private func positionReady() {
        guard let screen else { return }
        let visible = screen.visibleFrame, size = Self.setupSize
        let frame = floatingFrame(size: size, visible: visible)
            ?? CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                      width: size.width, height: size.height)
        panel?.setFrame(frame.integral, display: true)
    }

    private func adjust(_ event: NSEvent) {
        guard let display, var rect = region else { return }
        let dx: CGFloat = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
        let dy: CGFloat = event.keyCode == 125 ? -1 : event.keyCode == 126 ? 1 : 0
        let modifiers = event.modifierFlags.intersection([.shift, .command, .control, .option])
        if modifiers.isEmpty {
            rect = rect.offsetBy(dx: dx, dy: dy)
        } else if modifiers == .command || modifiers == .shift {
            let delta: CGFloat = modifiers == .command ? 1 : -1
            if dx < 0 { rect.origin.x -= delta }
            if dy < 0 { rect.origin.y -= delta }
            rect.size.width += abs(dx) * delta; rect.size.height += abs(dy) * delta
        } else { return }
        guard let area = display.globalPoints(from: rect),
              let local = display.localPoints(fromGlobal: area), display.localPixels(from: local) == rect,
              rect.width >= 8, rect.height >= 8 else { return }
        region = rect; (mask?.contentView as? CaptureRegionMaskView)?.clearRegion = local
        positionReady()
    }

    func advance() {
        if remaining != nil { finishPreparation(); return }
        guard !confirming, let confirm, service?.audioPreview.level.state != .disconnected else { return }
        confirming = true
        self.confirm = nil
        confirm()
    }

    private func finishPreparation() {
        guard let begin, service?.state == .preparing else { return }
        let pixels = region
        setupFrame = panel?.frame
        removeSetup()
        // Let AppKit remove the mask and controls before the first frame, including instant start.
        RunLoop.main.perform(inModes: [.common]) { begin(pixels) }
    }

    func startCountdown() {
        guard let service, begin != nil, remaining == nil else { return }
        guard service.countdownSeconds > 0 else { finishPreparation(); return }
        remaining = service.countdownSeconds
        countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, let n = self.remaining else { timer.invalidate(); return }
            if n == 1 { self.finishPreparation() } else { self.remaining = n - 1 }
        }
    }
    private func removeSetup() {
        service?.audioPreview.stop()
        confirming = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        countdown?.invalidate(); countdown = nil; begin = nil; confirm = nil
        mask?.close(); mask = nil; panel?.close(); panel = nil
        remaining = nil
    }

    func started(_ service: RecordingService) {
        self.service = service
        hiddenMain = nil
        if service.mode == .audio { showStatus(); return }
        guard let screen, let frame = floatingFrame(size: Self.barSize, visible: screen.visibleFrame) else {
            showStatus(); return
        }
        let bar = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bar.isOpaque = false; bar.backgroundColor = .clear; bar.level = .floating
        bar.hasShadow = false; bar.hidesOnDeactivate = false; bar.sharingType = .none
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; bar.isReleasedWhenClosed = false
        bar.isMovableByWindowBackground = service.windowSource != nil
        bar.contentView = NSHostingView(rootView: RecordingBar(service: service, controls: self, source: sourceTitle))
        bar.setFrame(frame, display: true)
        guard area?.intersects(bar.frame) != true else { bar.close(); showStatus(); return }
        panel = bar
        if let setupFrame, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           area?.intersects(setupFrame.union(frame)) != true, screen.visibleFrame.contains(setupFrame) {
            bar.setFrame(setupFrame, display: false)
            bar.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.animator().setFrame(frame, display: true)
            }
        } else { bar.orderFrontRegardless() }
    }

    private func showStatus() {
        guard status == nil, let service else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: sourceTitle, action: nil, keyEquivalent: "").isEnabled = false
        if service.mode != .audio {
            let audio = service.microphone ? service.audioPreview.source?.name ?? "音频输入已开启" : "仅录画面"
            menu.addItem(withTitle: "\(service.fps) fps · \(audio)", action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        let pause = menu.addItem(withTitle: "", action: #selector(toggle), keyEquivalent: "")
        pause.target = self; pauseItem = pause
        let stop = menu.addItem(withTitle: service.controlHint("停止并保存", "record.stop"),
                                action: #selector(stop), keyEquivalent: "")
        stop.target = self
        stop.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: nil)
        item.menu = menu; status = item
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        updateStatus()
    }
    @objc private func toggle() { service?.pauseResume() }
    @objc private func stop() { service?.stop() }
    func showGIFRestriction() {
        hideHint?.cancel()
        commandHint = "录制保存后再转 GIF"
        updateStatus()
        let hide = DispatchWorkItem { [weak self] in
            self?.commandHint = nil
            self?.updateStatus()
        }
        hideHint = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: hide)
    }
    func updateStatus() {
        guard let service, let button = status?.button else { return }
        let paused = service.state == .paused
        let changing = service.state == .pausing || service.state == .resuming
        let prefix = changing ? service.state.rawValue + " " : (paused ? "Ⅱ " : "● ")
        button.title = prefix + service.elapsedLabel + (commandHint.map { " · " + $0 } ?? "")
        button.toolTip = "\(sourceTitle) · \(service.state.rawValue)\n" + service.controlHint("停止并保存", "record.stop")
        button.setAccessibilityLabel("\(sourceTitle) · \(service.state.rawValue) · \(service.elapsedLabel)")
        pauseItem?.isEnabled = !changing
        let action = changing ? service.state.rawValue : service.controlHint(paused ? "继续录制" : "暂停录制", "record.pause")
        if pauseItem?.title != action {
            pauseItem?.title = action
            pauseItem?.image = NSImage(systemSymbolName: paused ? "play.circle" : "pause.circle", accessibilityDescription: nil)
        }
    }
    func dismiss(restore: Bool = false) {
        hideHint?.cancel(); hideHint = nil; commandHint = nil
        NotificationCenter.default.removeObserver(self)
        removeSetup()
        if let status { NSStatusBar.system.removeStatusItem(status); self.status = nil }
        pauseItem = nil
        if restore { hiddenMain?.orderFront(nil) }
        hiddenMain = nil; display = nil; service = nil; region = nil; setupFrame = nil
    }
}

private extension RecordingService {
    func controlHint(_ title: String, _ key: String) -> String {
        title + (shortcut(key).map { "    " + $0 } ?? "")
    }
}

private enum RecordingColors {
    static let coral = Color(red: 0.84, green: 0.21, blue: 0.26)
    static let amber = Color(red: 0.63, green: 0.35, blue: 0.05)
}

private struct RecordingButton: View {
    enum Tone { case neutral, accent, record }
    let title: String
    var symbol: String?
    var key: String?
    var tone: Tone = .neutral
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let color = tone == .accent ? CaptureStyle.action : CaptureStyle.tool
        return Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(title)
                if let key {
                    Text(key).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 4).frame(height: 18)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.22)))
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(tone == .record ? .white : color)
            .padding(.horizontal, 11).frame(height: 32)
            .background(tone == .record ? RecordingColors.coral : color.opacity(tone == .accent ? 0.11 : 0.07))
            .overlay(Color.black.opacity(hovered && enabled ? 0.06 : 0))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
    }
}

struct RecordingSetup: View {
    @ObservedObject var service: RecordingService
    @ObservedObject var controls: RecordingControls
    @ObservedObject var audio: RecordingAudioPreview
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var hint: String {
        if let hint = controls.commandHint { return hint }
        if controls.region != nil && !controls.confirming { return "方向键微调 · ⌘ 扩大 · ⇧ 缩小" }
        if let keys = service.shortcut("record.stop") { return "录制时按 \(keys) 停止并保存" }
        return controls.hasFloatingBar ? "录制时用浮条暂停或停止" : "录制时用菜单栏暂停或停止"
    }

    var body: some View {
        VStack(spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: service.mode.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(CaptureStyle.action)
                    .frame(width: 38, height: 38)
                    .background(CaptureStyle.action.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text(controls.sourceTitle).font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle).help(controls.sourceTitle)
                    Text("\(service.fps) fps · \(service.showCursor ? "显示指针" : "隐藏指针") · \(controls.hasFloatingBar ? "悬浮条控制" : "菜单栏控制")")
                        .font(.system(size: 11)).foregroundColor(CaptureStyle.tool)
                }
                Spacer(minLength: 0)
                if let n = controls.remaining {
                    HStack(spacing: 5) {
                        Text("\(n)").font(.system(size: 25, weight: .bold, design: .rounded))
                            .id(n).transition(reduced ? .identity : .scale.combined(with: .opacity))
                        Text("秒后开始").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(RecordingColors.coral).fixedSize()
                } else {
                    Label(service.countdownSeconds > 0 ? "倒计时 \(service.countdownSeconds) 秒" : "立即开始", systemImage: "timer")
                        .font(.system(size: 12, weight: .medium)).foregroundColor(CaptureStyle.tool).fixedSize()
                }
            }.frame(height: 40)
            HStack(spacing: 10) {
                RecordingButton(title: service.microphone ? "音频开" : "音频关",
                                symbol: service.microphone ? "mic.fill" : "mic.slash",
                                tone: service.microphone ? .accent : .neutral) {
                    service.microphone.toggle()
                    controls.refreshInput()
                }.disabled(controls.confirming)
                if service.microphone {
                    Menu {
                        Button("系统默认输入") { service.deviceID = ""; controls.refreshInput() }
                        ForEach(audio.sources) { source in
                            Button(source.name) { service.deviceID = source.id; controls.refreshInput() }
                        }
                    } label: {
                        Text(audio.source?.name ?? "选择输入设备").lineLimit(1).truncationMode(.middle)
                    }
                    .menuStyle(.borderlessButton).disabled(controls.confirming)
                    .help(audio.source?.name ?? "选择麦克风或虚拟音频设备")
                    Spacer(minLength: 0)
                    RecordingLevelView(level: audio.level)
                } else {
                    Text("仅录制画面").foregroundColor(CaptureStyle.muted)
                    Spacer()
                }
            }.font(.system(size: 12)).frame(height: 32)
            Divider()
            HStack(spacing: 8) {
                Text(hint).font(.system(size: 11)).foregroundColor(CaptureStyle.tool).lineLimit(1)
                Spacer(minLength: 0)
                RecordingButton(title: "取消", key: "Esc") { service.stop() }
                RecordingButton(title: controls.remaining == nil ? "开始录制" : "立即开始",
                                symbol: "record.circle", key: "↩", tone: .record) { controls.advance() }
                    .disabled(controls.remaining == nil && (controls.confirming || audio.level.state == .disconnected))
            }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
            .capturePanel(radius: 16)
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: controls.remaining)
    }
}

struct RecordingLevelView: View {
    let level: RecordingInputLevel
    var body: some View {
        Group {
            switch level.state {
            case .off: EmptyView()
            case .disconnected: Text("设备已断开，请重选").foregroundColor(RecordingColors.coral)
            case .needsPermission: Text("开始时申请授权").foregroundColor(CaptureStyle.muted)
            case .denied: Text("请开启麦克风权限").foregroundColor(RecordingColors.coral)
            case .unavailable: Text("电平不可用，请检查设备").foregroundColor(RecordingColors.amber)
            case .quiet: Text("未检测到声音，请检查输入").foregroundColor(RecordingColors.amber)
            case .listening:
                HStack(spacing: 3) {
                    ForEach(0..<14) { index in
                        Capsule().fill(CaptureStyle.action.opacity(Double(index) < level.value * 14 ? 1 : 0.16))
                            .frame(width: 4, height: 14)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("输入电平")
                .accessibilityValue("\(Int(level.value * 100))%")
            }
        }.font(.system(size: 11)).fixedSize()
    }
}

private struct RecordingBar: View {
    @ObservedObject var service: RecordingService
    @ObservedObject var controls: RecordingControls
    let source: String
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var visible = false
    var body: some View {
        let paused = service.state == .paused
        return HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle().fill(paused ? RecordingColors.amber : RecordingColors.coral).frame(width: 8, height: 8)
                    Text(service.elapsedLabel).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    if paused || service.state == .pausing || service.state == .resuming { Text(service.state.rawValue).font(.system(size: 11)).foregroundColor(RecordingColors.amber) }
                }
                Text(controls.commandHint ?? source).lineLimit(1).truncationMode(.middle)
                    .font(.system(size: 11)).foregroundColor(CaptureStyle.tool)
            }.frame(maxWidth: .infinity, alignment: .leading).help(source)
            Image(systemName: service.microphone ? "mic.fill" : "mic.slash")
                .foregroundColor(service.microphone ? CaptureStyle.action : CaptureStyle.muted)
                .accessibilityLabel(service.microphone ? "录制音频输入" : "仅录制画面")
                .help(service.microphone ? service.audioPreview.source?.name ?? "录制音频输入" : "仅录制画面")
            Divider().frame(height: 20)
            RecordingButton(title: paused ? "继续" : "暂停", symbol: paused ? "play.fill" : "pause.fill", tone: .accent) {
                service.pauseResume()
            }.disabled(service.state != .recording && !paused).help(service.controlHint(paused ? "继续录制" : "暂停录制", "record.pause"))
            RecordingButton(title: "停止", symbol: "stop.fill", tone: .record) { service.stop() }
                .help(service.controlHint("停止并保存", "record.stop"))
        }.padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .capturePanel(radius: 15)
            .opacity(visible || reduced ? 1 : 0)
            .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { visible = true } }
    }
}
