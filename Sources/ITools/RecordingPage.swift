import SwiftUI
import AppKit
import AVFoundation
import IToolsCore

struct RecordingPage: View {
    @ObservedObject var service: RecordingService
    @ObservedObject var shortcuts: ShortcutManager
    var standalone = false
    let togglePanel: () -> Void
    let editShortcuts: () -> Void
    @State private var selection = RecordingTargetSelection()
    @State private var hoveredMode: RecordingMode?
    private var target: RecordingTarget? { selection.target }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabs
    static let coral = Color(red: 0.835, green: 0.208, blue: 0.263)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            shortcutBar
            if service.isActive {
                RecordingSessionBar(recorder: service, stop: service.stop)
                    .padding(18).instrumentSurface().transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    modeTabs
                    switch service.mode {
                    case .display, .window:
                        RecordingTargetPicker(mode: service.mode, selection: $selection).id(service.mode)
                    case .region:
                        instructions("在任意一块屏幕上拖动框选", detail: "选好后用方向键微调位置，按住 ⌘ 或 ⇧ 加方向键调整边界。")
                    case .audio:
                        instructions("只录制所选音频输入", detail: "选好 M4A 保存位置后开始录音，无需屏幕录制权限。点菜单栏计时器可暂停。")
                    }
                    options
                    Divider()
                    HStack(spacing: 12) {
                        Label(note, systemImage: service.mode == .window ? "lock.shield" : "info.circle")
                            .font(.system(size: 12)).foregroundColor(InterfaceStyle.secondary).lineLimit(2)
                        Spacer(minLength: 0)
                        Button(action: begin) {
                            Label(actionTitle, systemImage: service.mode == .region ? "viewfinder" : "record.circle")
                                .frame(minWidth: 100)
                        }.buttonStyle(RecordingActionStyle(primary: true)).disabled(!ready || service.converting)
                    }
                }
                .padding(18).background(InterfaceStyle.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(InterfaceStyle.border.opacity(0.55)))
                .accentColor(accent)
                .onChange(of: service.mode) { selection.modeChanged(to: $0) }
                if !standalone {
                    outcome
                    ForEach(service.recoveries) { item in recovery(item).padding(14).instrumentSurface() }
                    videoTools
                }
            }
        }
        .onChange(of: service.isActive) { _ in
            if standalone { togglePanel() }
        }
    }

    private var shortcutBar: some View {
        HStack(spacing: 16) {
            Button(action: togglePanel) {
                HStack(spacing: 6) {
                    Label(standalone ? "录屏与录音" : "独立面板", systemImage: standalone ? "record.circle" : "macwindow.badge.plus")
                        .font(.system(size: standalone ? 16 : 13, weight: .semibold))
                    ShortcutBadge(keys: shortcuts.display("quick.recording"))
                }
            }
            .foregroundColor(standalone ? InterfaceStyle.text : accent)
            .help(standalone ? "收起录制面板" : "在主窗口外选择录制内容")
            Spacer(minLength: 0)
            Button(action: editShortcuts) {
                HStack(spacing: 5) {
                    Text("暂停 / 继续")
                    ShortcutBadge(keys: shortcuts.display("record.pause"))
                }
            }.help("设置暂停与继续的快捷键")
            Button(action: editShortcuts) {
                HStack(spacing: 5) {
                    Text("停止并保存")
                    ShortcutBadge(keys: shortcuts.display("record.stop"))
                }
            }.help("设置停止并保存的快捷键")
            Button(action: editShortcuts) {
                Image(systemName: "keyboard").font(.system(size: 16)).frame(width: 24, height: 24)
            }.foregroundColor(accent).help("修改录屏与录音快捷键").accessibilityLabel("修改录屏与录音快捷键")
            if standalone {
                Button(action: togglePanel) {
                    Image(systemName: "xmark").frame(width: 24, height: 24).background(Color.primary.opacity(0.07), in: Circle())
                }.keyboardShortcut(.cancelAction).help("关闭面板（Esc）").accessibilityLabel("关闭录制面板")
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundColor(InterfaceStyle.secondary)
        .buttonStyle(.plain).lineLimit(1)
    }

    private var modeTabs: some View {
        HStack(spacing: 4) {
            ForEach(RecordingMode.allCases, id: \.self) { mode in
                let selected = mode == service.mode
                Button { service.mode = mode } label: {
                    Label(mode.rawValue, systemImage: mode.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(selected || hoveredMode == mode ? accent : InterfaceStyle.secondary)
                        .frame(maxWidth: .infinity, minHeight: 35)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8).fill(InterfaceStyle.raised)
                                    .shadow(color: .black.opacity(0.09), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "recordingMode", in: tabs)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hoveredMode = mode }
                        else if hoveredMode == mode { hoveredMode = nil }
                    }
                    .modifier(HoverNavigation(allowed: !selected && selection.allowsHover) {
                        if selection.allowsHover { service.mode = mode }
                    })
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(4).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: service.mode)
    }

    private func instructions(_ title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: service.mode.symbol).font(.system(size: 30, weight: .medium))
                .frame(width: 64, height: 64).foregroundColor(accent)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundColor(InterfaceStyle.secondary)
        }.frame(maxWidth: .infinity, minHeight: 200)
        .background(accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.35),
                                                                 style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 12) {
            if service.mode != .audio {
                HStack(spacing: 20) {
                    Label("帧率", systemImage: "film")
                    Picker("帧率", selection: $service.fps) {
                        ForEach([15, 30, 60], id: \.self) { Text("\($0) fps") }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 188)
                    Spacer(minLength: 0)
                    Picker("倒计时", selection: $service.countdownSeconds) {
                        Text("关闭").tag(0); Text("3 秒").tag(3); Text("5 秒").tag(5)
                    }.frame(width: 140)
                    Toggle("显示鼠标", isOn: $service.showCursor)
                }
            }
            HStack(spacing: 12) {
                if service.mode == .audio {
                    Label("音频输入", systemImage: "mic")
                } else {
                    Toggle("麦克风", isOn: $service.microphone)
                }
                if service.microphone || service.mode == .audio {
                    Picker("输入设备", selection: $service.deviceID) {
                        Text("系统默认输入").tag("")
                        ForEach(service.audioDevices, id: \.uniqueID) { device in Text(device.localizedName).tag(device.uniqueID) }
                    }.frame(maxWidth: 355)
                } else {
                    Text("仅录画面").foregroundColor(InterfaceStyle.secondary)
                }
                Spacer(minLength: 0)
                if let keys = shortcuts.badge(modeShortcut.id) {
                    Text(modeShortcut.title).foregroundColor(InterfaceStyle.secondary)
                    ShortcutBadge(keys: keys)
                }
            }
            .help("如需录制系统声音，可选择已配置的虚拟音频输入。")
        }.toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .medium))
    }

    private var modeShortcut: (id: String, title: String) {
        switch service.mode {
        case .display: return ("record.full", "录制主屏幕")
        case .region: return ("record.region", "框选区域")
        case .window: return ("record.window", "选择窗口")
        case .audio: return ("record.audio", "开始录音")
        }
    }

    private var ready: Bool {
        switch service.mode {
        case .display: return target != nil && target?.window == nil
        case .window: return target?.window != nil
        case .region, .audio: return true
        }
    }
    private var actionTitle: String {
        switch service.mode {
        case .region: return "框选录制区域"
        case .audio: return "开始录音…"
        case .display, .window: return "准备录制…"
        }
    }
    private var note: String {
        switch service.mode {
        case .display: return target == nil ? "请选择要录制的显示器。" : "将录下这块屏幕上的所有内容，包括通知。"
        case .window: return "只录所选窗口，其他窗口遮挡也不会入镜。"
        case .region: return "选区内的所有内容都会入镜，按 Esc 取消。"
        case .audio: return "要录系统声音，请选择已配置的虚拟音频输入。"
        }
    }
    private func begin() {
        guard ready else { return }
        switch service.mode {
        case .region: service.selectRegion()
        case .audio: service.start(audioOnly: true)
        case .display, .window:
            if let target { service.start(displayID: target.displayID, window: target.window) }
        }
    }
    private var videoTools: some View {
        HStack(spacing: 10) {
            Text("视频处理").font(.system(size: 14, weight: .semibold))
            if service.converting { ProgressView().controlSize(.small) }
            Spacer()
            Button { service.exportVideo(trim: true) } label: { Label("裁剪视频", systemImage: "scissors") }
                .help(shortcuts.menuTitle("裁剪视频", "record.trim"))
            Button { service.exportVideo(trim: false) } label: { Label("压缩至 720p", systemImage: "arrow.down.right.and.arrow.up.left") }
                .help(shortcuts.menuTitle("压缩至 720p", "record.compress"))
            Button { service.convertGIF() } label: { Label("转为 GIF", systemImage: "photo.stack") }
                .help(shortcuts.menuTitle("支持 30 秒以内的视频，输出 10 fps、最长边 720 px。", "record.gif"))
        }.padding(14).instrumentSurface().disabled(service.converting)
    }

    @ViewBuilder private var outcome: some View {
        switch service.outcome {
        case .saved(let url):
            HStack {
                Image(systemName: "checkmark.circle").foregroundColor(.green)
                Text(url.lastPathComponent).lineLimit(1); Spacer()
                fileActions(url, playable: true)
            }.padding(14).instrumentSurface()
        case .failed:
            Label("录制失败，未生成文件", systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                .padding(14).instrumentSurface()
        case .retained, .checkFiles, nil: EmptyView()
        }
    }

    private func recovery(_ item: RecordingRecovery) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if case .retained(let file, let reason, _, _) = service.outcome, file == item.file {
                    Label(reason.rawValue, systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                } else {
                    Label("待核对的录制文件", systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                }
                if let date = item.date { Text(date, format: .dateTime.month().day().hour().minute()).foregroundColor(.secondary) }
                Spacer()
                Button("仅移除提示") { service.dismissRecovery(item) }
                    .help("保留磁盘上的文件，只从此列表移除").disabled(service.converting || service.isActive)
            }
            if let target = item.other {
                Text("无法确认保存结果，请在访达中核对两份文件。")
                ForEach([target, item.file], id: \.self) { url in
                    HStack {
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(url.path)
                        Spacer()
                        fileActions(url, playable: false)
                    }
                }
            } else {
                let playable = item.playable && item.isOriginal
                Text(playable ? "原件已保留，请先播放检查，再另存副本。" : "无法确认原件或播放状态，请在访达中核对原路径。")
                    .foregroundColor(.secondary).font(.system(size: 12))
                HStack {
                    Text(item.file.path).lineLimit(1).truncationMode(.middle).help(item.file.path)
                    Spacer()
                    if playable {
                        Button("另存副本…") { service.saveRecoveryCopy(item) }.disabled(service.converting || service.isActive)
                    }
                    fileActions(item.file, playable: playable, recovery: item)
                }
            }
        }
    }

    @ViewBuilder private func fileActions(_ url: URL, playable: Bool, recovery: RecordingRecovery? = nil) -> some View {
        if playable {
            if ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) {
                Button("裁剪副本") {
                    if recovery.map(service.verifyRecovery) ?? true { service.showTrim(url) }
                }.disabled(service.converting || service.isActive)
            }
            Button("打开") { if recovery.map(service.verifyRecovery) ?? true { NSWorkspace.shared.open(url) } }
        }
        Button("在访达显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

struct RecordingActionStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .foregroundColor(primary ? .white : accent)
            .padding(.horizontal, 16).frame(height: 36)
            .background(primary ? RecordingPage.coral : accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .brightness(configuration.isPressed ? -0.07 : enabled && hover ? 0.045 : 0)
            .opacity(enabled ? 1 : 0.43)
            .onHover { hover = $0 }
    }
}

struct RecordingSessionBar: View {
    @ObservedObject var recorder: RecordingService
    let stop: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: recorder.state == .paused ? "pause.circle.fill" : "record.circle.fill")
                .font(.system(size: 22)).foregroundColor(recorder.state == .paused ? .orange : RecordingPage.coral)
            VStack(alignment: .leading, spacing: 4) {
                Text(recorder.state.rawValue + "  " + recorder.elapsedLabel)
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                if !recorder.sourceTitle.isEmpty {
                    Text(recorder.sourceTitle).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            if recorder.state == .recording || recorder.state == .paused {
                Button { recorder.pauseResume() } label: {
                    Label(recorder.state == .paused ? "继续" : "暂停", systemImage: recorder.state == .paused ? "play.fill" : "pause.fill")
                }.buttonStyle(RecordingActionStyle(primary: false))
            }
            if recorder.state == .stopping { ProgressView().controlSize(.small) }
            else {
                Button(action: stop) {
                    Label(recorder.state == .preparing ? "取消准备" : "停止并保存", systemImage: recorder.state == .preparing ? "xmark" : "stop.fill")
                }.buttonStyle(RecordingActionStyle(primary: true))
            }
        }
    }
}
