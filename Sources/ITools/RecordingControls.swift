import AppKit
import AVFoundation
import SwiftUI
import IToolsCore

final class RecordingControls: NSObject, ObservableObject {
    @Published private(set) var remaining: Int?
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
    }
    private var area: CGRect? { region.flatMap { display?.globalPoints(from: $0) } }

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
        ready.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            switch event.keyCode {
            case 53: self.service?.stop()
            case 13 where event.modifierFlags.contains(.command): self.service?.stop()
            case 36, 76: if !event.isARepeat { self.advance() }
            case 123...126:
                guard self.remaining == nil, self.region != nil else { return event }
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
        if screen?.captureGeometry != display {
            service.stop()
        } else if service.state == .preparing {
            positionReady()
        } else if let panel, let area, let screen,
                  !screen.visibleFrame.contains(panel.frame) || panel.frame.intersects(area) {
            panel.close(); self.panel = nil; showStatus()
        }
    }

    private func positionReady() {
        guard let screen else { return }
        let visible = screen.visibleFrame, size = CGSize(width: 422, height: 126)
        let frame = area.flatMap { Self.barFrame(around: $0, visible: visible, size: size) }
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
        if remaining != nil {
            let run = begin
            setupFrame = panel?.frame
            removeSetup()
            run?(region)
        } else {
            guard !confirming, service?.audioPreview.level.state != .disconnected else { return }
            confirming = true
            let accept = confirm; confirm = nil
            accept?()
        }
    }
    func startCountdown() {
        guard begin != nil else { return }
        remaining = 3
        countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, let n = self.remaining else { timer.invalidate(); return }
            if n == 1 { self.advance() } else { self.remaining = n - 1 }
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

    func started() {
        guard let service else { return }
        hiddenMain = nil
        guard let screen, let area,
              let frame = Self.barFrame(around: area, visible: screen.visibleFrame, size: CGSize(width: 242, height: 48)) else {
            showStatus(); return
        }
        let bar = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bar.isOpaque = false; bar.backgroundColor = .clear; bar.level = .floating
        bar.hasShadow = false; bar.hidesOnDeactivate = false; bar.sharingType = .none
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; bar.isReleasedWhenClosed = false
        bar.contentView = NSHostingView(rootView: RecordingBar(service: service))
        bar.setFrame(frame, display: true)
        guard !bar.frame.intersects(area) else { bar.close(); showStatus(); return }
        panel = bar
        if let setupFrame, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           !setupFrame.union(frame).intersects(area), screen.visibleFrame.contains(setupFrame) {
            bar.setFrame(setupFrame, display: false)
            bar.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16; context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.animator().setFrame(frame, display: true)
            }
        } else { bar.orderFrontRegardless() }
    }

    private func showStatus() {
        guard status == nil, service != nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        let pause = menu.addItem(withTitle: "暂停录制", action: #selector(toggle), keyEquivalent: "")
        pause.target = self; pauseItem = pause
        menu.addItem(withTitle: "停止并保存", action: #selector(stop), keyEquivalent: "").target = self
        item.menu = menu; status = item
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        updateStatus()
    }
    @objc private func toggle() { service?.pauseResume() }
    @objc private func stop() { service?.stop() }
    func updateStatus() {
        guard let service, let button = status?.button else { return }
        let paused = service.state == .paused
        button.title = (paused ? "Ⅱ " : "● ") + service.elapsedLabel
        button.toolTip = "iTools · " + service.state.rawValue
        pauseItem?.title = paused ? "继续录制" : "暂停录制"
    }
    func dismiss(restore: Bool = false) {
        NotificationCenter.default.removeObserver(self)
        removeSetup()
        if let status { NSStatusBar.system.removeStatusItem(status); self.status = nil }
        pauseItem = nil
        if restore { hiddenMain?.orderFront(nil) }
        hiddenMain = nil; display = nil; service = nil; region = nil; setupFrame = nil
    }
}

struct RecordingSetup: View {
    @ObservedObject var service: RecordingService
    @ObservedObject var controls: RecordingControls
    @ObservedObject var audio: RecordingAudioPreview
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                if let n = controls.remaining {
                    Text("\(n)").font(.title.bold()).foregroundColor(CaptureStyle.active)
                        .frame(width: 32).id(n).transition(reduced ? .identity : .scale.combined(with: .opacity))
                    Text("秒后开始录制")
                } else {
                    Text(controls.region.map { "\(Int($0.width)) × \(Int($0.height))" } ?? "主屏幕").fontWeight(.semibold)
                    Text("\(service.fps) fps").foregroundColor(CaptureStyle.muted)
                }
                Spacer()
                Text(controls.region != nil && controls.remaining == nil ? "方向键微调 · ⌘ 扩大 · ⇧ 缩小" : "Esc 取消")
                    .font(.system(size: 11)).foregroundColor(CaptureStyle.muted)
            }.frame(height: 25)
            HStack(spacing: 8) {
                if service.microphone {
                    Menu {
                        Button("系统默认输入") { service.deviceID = ""; controls.refreshInput() }
                        ForEach(audio.sources) { source in
                            Button(source.name) { service.deviceID = source.id; controls.refreshInput() }
                        }
                    } label: {
                        Label(audio.source?.name ?? "选择输入设备", systemImage: "waveform").lineLimit(1)
                    }
                    .menuStyle(.borderlessButton).disabled(controls.confirming)
                    .help(audio.source?.name ?? "选择麦克风或虚拟音频设备")
                    Spacer(minLength: 0)
                    RecordingLevelView(level: audio.level)
                } else {
                    Text("只录制画面，不录制声音").foregroundColor(CaptureStyle.muted)
                    Spacer()
                }
            }.font(.system(size: 12)).frame(height: 26)
            HStack {
                Button { service.microphone.toggle(); controls.refreshInput() } label: {
                    Label(service.microphone ? "音频开" : "音频关", systemImage: service.microphone ? "mic.fill" : "mic.slash")
                }.buttonStyle(CaptureButtonStyle(selected: service.microphone))
                    .disabled(controls.confirming)
                Spacer()
                Button("取消") { service.stop() }.buttonStyle(CaptureButtonStyle())
                Button(controls.remaining == nil ? "开始录制 · 3 秒" : "跳过倒数") { controls.advance() }
                    .buttonStyle(CaptureButtonStyle(prominent: true))
                    .disabled(controls.remaining == nil && (controls.confirming || audio.level.state == .disconnected))
            }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
            .capturePanel().animation(reduced ? nil : .easeOut(duration: 0.15), value: controls.remaining)
    }
}

struct RecordingLevelView: View {
    let level: RecordingInputLevel
    var body: some View {
        Group {
            switch level.state {
            case .off: EmptyView()
            case .disconnected: Text("设备已断开，请重选").foregroundColor(.red)
            case .needsPermission: Text("开始时申请授权").foregroundColor(CaptureStyle.muted)
            case .denied: Text("请开启麦克风权限").foregroundColor(.red)
            case .unavailable: Text("电平不可用，请检查设备").foregroundColor(.orange)
            case .quiet: Text("未检测到声音，请检查输入").foregroundColor(.orange)
            case .listening:
                ProgressView(value: level.value).progressViewStyle(.linear).frame(width: 100)
                    .accessibilityLabel("输入电平")
            }
        }.font(.system(size: 11)).fixedSize()
    }
}

private struct RecordingBar: View {
    @ObservedObject var service: RecordingService
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var visible = false
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(service.state == .paused ? Color.orange : .red).frame(width: 8, height: 8)
            Text(service.elapsedLabel).monospacedDigit().fontWeight(.medium)
            Divider().frame(height: 18)
            Button { service.pauseResume() } label: {
                Label(service.state == .paused ? "继续" : "暂停", systemImage: service.state == .paused ? "play.fill" : "pause.fill")
            }.buttonStyle(CaptureButtonStyle())
            Button { service.stop() } label: {
                Label("停止", systemImage: "stop.fill").foregroundColor(.red)
            }.buttonStyle(CaptureButtonStyle())
        }.frame(maxWidth: .infinity, maxHeight: .infinity).capturePanel()
            .opacity(visible || reduced ? 1 : 0)
            .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { visible = true } }
    }
}
