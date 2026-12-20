import SwiftUI
import AppKit
import IToolsCore
import UniformTypeIdentifiers

// Measure the scroll document and the fixed bars, independently of the current viewport.
struct QuickPanelHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private extension View {
    func measurePanelHeight() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: QuickPanelHeight.self, value: proxy.size.height)
        })
    }
}

struct QuickPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var monitor: MonitorService
    @ObservedObject var preferences: QuickPanelPreferences
    @ObservedObject var system: QuickSystemService
    @ObservedObject var awake: AwakeService
    @ObservedObject var recorder: RecordingService
    @ObservedObject var clipboard: ClipboardService
    @ObservedObject var shortcuts: ShortcutManager
    let run: (QuickAction) -> Void
    let openSystem: (SystemShortcut) -> Void
    let navigate: (ToolPage) -> Void
    let close: () -> Void
    let quit: () -> Void
    let stopRecording: () -> Void
    var includesBackground = true
    @State private var editing = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                AppBrandIcon(size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(editing ? "自定义快捷入口" : "iTools").font(.system(size: 16, weight: .semibold))
                    if !editing {
                        HStack(spacing: 6) {
                            Text("快捷操作").font(.system(size: 10))
                            ShortcutBadge(keys: shortcuts.badge("app.toolbox")).help("打开或收起菜单栏面板")
                        }.foregroundColor(InterfaceStyle.secondary)
                    }
                }
                Spacer()
                if !editing {
                    if !shortcuts.failures.isEmpty {
                        Button("修改冲突快捷键…") { close(); model.showShortcutConflicts?() }
                            .font(.system(size: 11)).foregroundColor(accent)
                    }
                    Button("打开主窗口") { navigate(.overview) }.font(.system(size: 11))
                }
                HoverTabs(first: "面板", second: "编辑", selection: $editing, delay: 140).frame(width: 90)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11)) }.help("关闭")
            }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 12).measurePanelHeight()
            Rectangle().fill(InterfaceStyle.border.opacity(0.6)).frame(height: 0.5).measurePanelHeight()
            if recorder.isActive {
                recordingBar.padding(.horizontal, 12).padding(.top, 10).measurePanelHeight()
            }
            GlassScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    if editing {
                        QuickPanelSettingsView(preferences: preferences, shortcuts: shortcuts)
                    } else {
                        if awake.active {
                            HStack(spacing: 5) {
                                Image(systemName: "cup.and.saucer.fill")
                                Text(awake.keepsDisplay ? "防休眠 · 保持亮屏" : "正在防止自动休眠")
                                Text(awake.deadlineLabel)
                                Spacer()
                                Button("停止防休眠") { awake.stop() }
                            }.font(.system(size: 11)).foregroundColor(.green)
                        }
                        if preferences.actions.isEmpty {
                            Text("切到右上角「编辑」添加快捷操作").font(.system(size: 12)).foregroundColor(.secondary)
                        } else {
                            actions(Array(preferences.actions.prefix(5)), title: "常用操作", prominent: true)
                        }
                        PinGroupControls(capture: model.capture, shortcut: shortcuts.badge("capture.togglePins"))
                        if preferences.showMetrics {
                            CompactMetrics(monitor: monitor, navigate: navigate)
                        }
                        if preferences.actions.count > 5 {
                            actions(Array(preferences.actions.dropFirst(5)), title: "更多操作")
                        }
                        systemShortcuts
                    }
                }.padding(12).measurePanelHeight()
            }.id(editing)
            Rectangle().fill(InterfaceStyle.border.opacity(0.6)).frame(height: 0.5).measurePanelHeight()
            HStack {
                Label("开机 " + uptime, systemImage: "clock").font(.system(size: 10)).foregroundColor(InterfaceStyle.secondary)
                Spacer()
                Button { close(); model.showShortcutSettings?(nil) } label: {
                    HStack(spacing: 6) {
                        Label("快捷键与操作指南", systemImage: "keyboard")
                        ShortcutBadge(keys: shortcuts.badge("app.guide"))
                    }.font(.system(size: 11, weight: .medium)).foregroundColor(accent)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(accent.opacity(0.09)).cornerRadius(7)
                        .contentShape(Rectangle())
                }.help("查看功能分组、操作说明，并直接修改快捷键")
                    .accessibilityIdentifier("itools.quick-panel.shortcut-guide")
                Button { navigate(.settings) } label: { Image(systemName: "gearshape") }.help("iTools 设置")
                Menu {
                    Toggle("显示实时状态", isOn: $preferences.showMetrics)
                    Button(clipboard.enabled ? "暂停剪贴板记录" : "开启剪贴板记录") { clipboard.enabled.toggle() }
                    Button("粘贴队列下一项") { close(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { clipboard.pasteNext() } }
                    Divider()
                    Button("系统状态详情") { navigate(.monitor) }
                    Button("自定义快捷入口") { editing = true }
                    Divider()
                    Button("退出 iTools") { quit() }
                } label: { Image(systemName: "ellipsis").frame(width: 28, height: 24).contentShape(Rectangle()) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28).help("更多操作")
            }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 10).measurePanelHeight()
        }.background(Group { if includesBackground { FrostedBackground() } })
            .foregroundColor(InterfaceStyle.text).accentColor(accent).buttonStyle(ToolButtonStyle())
    }
    private var recordingBar: some View {
        RecordingSessionBar(recorder: recorder, stop: stopRecording)
            .padding(10).background(InterfaceStyle.surface.opacity(0.68), in: RoundedRectangle(cornerRadius: 12))
    }

    private func actions(_ items: [QuickAction], title: String, prominent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12, weight: .semibold)).padding(.leading, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7, alignment: .top), count: 5), spacing: 7) {
                ForEach(items) { action in
                    QuickActionButton(action: action, prominent: prominent, active: isActive(action), enabled: isEnabled(action),
                                      shortcut: shortcuts.badge("quick." + action.rawValue)) { run(action) }
                        .layoutPreview(action, service: model.windows)
                }
            }
        }
    }

    private var systemShortcuts: some View {
        HStack(spacing: 0) {
            ForEach(SystemShortcut.allCases) { shortcut in
                Button { openSystem(shortcut) } label: {
                    VStack(spacing: 5) {
                        if let url = shortcut.url {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28)
                        } else { Image(systemName: "app").frame(width: 28, height: 28) }
                        Text(shortcut.title).font(.system(size: 10))
                    }.frame(maxWidth: .infinity).padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain).help(shortcut.title)
            }
        }.padding(.horizontal, 4).instrumentSurface(radius: 12)
    }

    private var uptime: String {
        let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
        return "\(minutes / 1440)天 \(minutes / 60 % 24)小时 \(minutes % 60)分钟"
    }
    private func isActive(_ action: QuickAction) -> Bool {
        switch action {
        case .awake: return awake.active
        case .keepDisplay: return awake.active && awake.keepsDisplay
        case .darkMode: return system.dark
        case .dockAutoHide: return system.dockHidden
        case .menuBarAutoHide: return system.menuHidden
        case .desktopCover: return system.desktopCovered
        case .recording: return recorder.isActive
        default: return false
        }
    }
    private func isEnabled(_ action: QuickAction) -> Bool {
        switch action {
        case .screenshot,.ocr,.colorPicker: return model.captureEnabled
        case .recording: return model.recordingEnabled
        case .files: return model.filesEnabled
        default: return true
        }
    }
}
private struct QuickActionButton: View {
    let action: QuickAction
    let prominent: Bool
    let active: Bool
    let enabled: Bool
    let shortcut: String?
    let run: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    private var tint: Color {
        switch action {
        case .screenshot: return InterfaceStyle.violet
        case .recording: return .red
        case .awake, .keepDisplay, .files: return InterfaceStyle.amber
        case .darkMode, .screenSaver, .menuBarAutoHide: return InterfaceStyle.violet
        case .cleanScreen, .cleanKeyboard, .desktopCover, .ocr: return InterfaceStyle.cyan
        case .clipboard, .colorPicker, .emptyTrash: return InterfaceStyle.pink
        default: return accent
        }
    }
    private var label: String {
        switch action {
        case .screenshot: return "截图"
        case .clipboard: return "剪贴板"
        case .ocr: return "提取文字"
        case .recording: return "录屏"
        case .splitScreen: return "分屏"
        default: return action.title
        }
    }
    private var helpText: String {
        guard enabled else { return "请先在设置中启用相关模块" }
        let title = action.title + (shortcut.map { "  " + $0 } ?? "")
        if action == .screenshot {
            return title + "\n" + action.detail + "\n按住空格拖动选区，方向键微调。\n空格或 ⌘T 贴图会保存并复制，点「仅贴图」保留剪贴板。"
        }
        return action.detail == action.title ? title : title + "\n" + action.detail
    }
    var body: some View {
        Button(action: run) {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(scheme == .dark ? 0.14 : 0.65))
                        RoundedRectangle(cornerRadius: 11).fill(tint.opacity(scheme == .dark ? 0.18 : 0.10))
                        if active {
                            RoundedRectangle(cornerRadius: 11).fill(LinearGradient(colors: [tint, tint.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                        Image(systemName: action.icon).font(.system(size: prominent ? 20 : 17, weight: .medium))
                            .foregroundColor(active ? .white : tint)
                    }.frame(width: prominent ? 42 : 36, height: prominent ? 42 : 36)
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.white.opacity(scheme == .dark ? 0.20 : 0.65), lineWidth: 0.7))
                    if active {
                        Image(systemName: "checkmark").font(.system(size: 6.5, weight: .bold)).foregroundColor(tint)
                            .frame(width: 11, height: 11).background(Color.white).clipShape(Circle()).offset(x: 3, y: -3)
                    }
                }
                VStack(spacing: 1) {
                    Text(label).font(.system(size: prominent ? 12 : 10.5, weight: prominent ? .medium : .regular))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if enabled, let shortcut = shortcut {
                        Text(shortcut).font(.system(size: 10, weight: .medium)).foregroundColor(accent)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }.frame(minHeight: 17, alignment: .top).frame(maxWidth: .infinity)
            }.padding(.top, 3).padding(.horizontal, 2).padding(.bottom, 1)
                .background(active ? tint.opacity(0.09) : Color.white.opacity(hovering ? 0.18 : 0)).cornerRadius(10)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? tint.opacity(0.22) : Color.white.opacity(hovering ? 0.3 : 0), lineWidth: 0.7))
                .contentShape(Rectangle()).opacity(enabled ? 1 : 0.4)
        }.buttonStyle(.plain).disabled(!enabled).onHover { hovering = $0 }
            .help(helpText)
            .accessibilityLabel(action.title + (active ? "，已开启" : ""))
            .accessibilityHint(enabled ? (shortcut ?? "") : "请先在设置中启用相关模块")
    }
}
private struct CompactMetrics: View {
    @ObservedObject var monitor: MonitorService
    let navigate: (ToolPage) -> Void
    @State private var expanded = false

    var body: some View {
        let snapshot = monitor.snapshot
        DisclosureGroup(isExpanded: $expanded) {
            QuickStatusCards(monitor: monitor, navigate: navigate).padding(.top, 8)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "waveform.path.ecg").foregroundColor(InterfaceStyle.cyan)
                if monitor.enabled {
                    Text("CPU " + snapshot.cpuReading)
                    Text("内存 " + snapshot.memoryReading)
                    Text("GPU " + MetricFormatting.percent(snapshot.gpu))
                } else { Text("监控已暂停") }
                Spacer()
                Text(expanded ? "收起" : "查看曲线").foregroundColor(accent)
            }.font(.system(size: 11, weight: .medium)).monospacedDigit().contentShape(Rectangle())
                .onTapGesture { expanded.toggle() }
        }
        .padding(10).instrumentSurface(radius: 10)
        .modifier(HoverNavigation(delay: 180, allowed: !expanded) { expanded = true })
    }
}

struct QuickStatusCards: View {
    @ObservedObject var monitor: MonitorService
    let navigate: (ToolPage) -> Void
    private var s: MonitorSnapshot { monitor.snapshot }
    var memoryValue: String { monitor.enabled ? s.memoryReading : "—" }
    var diskValue: String { monitor.enabled ? s.diskReading : "—" }
    var addresses: [MonitorSnapshot.LocalAddress] { monitor.enabled ? s.localAddresses : [] }
    @discardableResult
    func copyAddress(_ address: MonitorSnapshot.LocalAddress, using copy: (String) -> Bool = copyText) -> Bool {
        guard addresses.contains(address) else {
            NoticeCenter.shared.success("本机 IP 已更新，请重新选择")
            return false
        }
        let copied = copy(address.ip)
        NoticeCenter.shared.success(copied ? "已复制本机 IP" : "未能复制本机 IP")
        return copied
    }
    private func percentage(_ value: Double?) -> String { MetricFormatting.percent(monitor.enabled ? value : nil) }
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                ActivityBadge(title: monitor.enabled ? "实时监测" : "监控已暂停", active: monitor.enabled)
                Spacer()
                if monitor.enabled { Text("每 2 秒更新").font(.system(size: 10)).foregroundColor(InterfaceStyle.secondary) }
                else { Button("开启监控") { monitor.enabled = true }.font(.system(size: 11)) }
            }
            HStack(alignment: .top, spacing: 10) {
                statusCard("CPU", icon: "cpu", value: monitor.enabled ? s.cpuReading : "—", color: accent) {
                    HistoryChart(values: monitor.enabled ? monitor.cpuHistory : [], color: accent).frame(height: 28)
                    Text("用户 \(percentage(s.cpuUser))   系统 \(percentage(s.cpuSystem))")
                }
                statusCard("内存", icon: "memorychip", value: memoryValue, color: InterfaceStyle.cyan) {
                    HistoryChart(values: monitor.enabled ? monitor.memoryHistory : [], color: InterfaceStyle.cyan).frame(height: 28)
                    Text(monitor.enabled && s.memoryPercent != nil ? "\(bytes(s.memoryUsed)) / \(bytes(s.memoryTotal))" : "等待可用读数")
                }
            }
            HStack(alignment: .top, spacing: 10) {
                statusCard("GPU", icon: "rectangle.3.offgrid", value: percentage(s.gpu), color: InterfaceStyle.violet) {
                    UsageTrack(value: monitor.enabled ? s.gpu : nil, color: InterfaceStyle.violet)
                    Text(monitor.enabled ? (s.gpuDevices.count > 1 ? "多显卡取最高使用率" : (s.gpuDevices.first ?? "驱动未提供读数")) : "已暂停").lineLimit(1)
                }
                statusCard("磁盘", icon: "internaldrive", value: diskValue, color: InterfaceStyle.cyan) {
                    UsageTrack(value: monitor.enabled ? s.diskPercent : nil, color: InterfaceStyle.cyan)
                    Text(monitor.enabled && s.diskPercent != nil ? "可用 \(s.diskFreeReading) / \(bytes(s.diskTotal))" : "等待可用读数").lineLimit(1)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        InstrumentIcon(name: "network", color: InterfaceStyle.cyan, size: 24)
                        Text("网络").font(.system(size: 11, weight: .medium))
                        Spacer()
                    }
                    if monitor.enabled, let status = s.networkStatus {
                        Text(status).font(.system(size: 13, weight: .medium))
                    } else {
                        HStack(spacing: 12) {
                            rate(s.download, symbol: "arrow.down", color: InterfaceStyle.cyan)
                            rate(s.upload, symbol: "arrow.up", color: accent)
                        }
                    }
                    if addresses.count > 1 {
                        Menu("选择复制 IP（\(addresses.count)）") {
                            ForEach(addresses, id: \.self) { address in
                                Button(address.label) { copyAddress(address) }
                            }
                        }.menuStyle(.borderlessButton).controlSize(.small).fixedSize()
                    } else if let address = addresses.first {
                        Button(address.ip) { copyAddress(address) }
                            .buttonStyle(.plain).font(.system(size: 10)).foregroundColor(accent)
                            .help("点击复制 " + address.label).accessibilityLabel("复制 " + address.label)
                    } else { Text(monitor.enabled ? "暂无物理接口 IPv4" : "已暂停").font(.system(size: 10)).foregroundColor(InterfaceStyle.secondary) }
                }.frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading).padding(10).instrumentSurface(tint: InterfaceStyle.cyan)
                statusCard("温度 / 风扇", icon: "fanblades", value: monitor.enabled ? s.cpuTemperature.map { String(format: "%.0f°C", $0) } ?? "—" : "—", color: InterfaceStyle.amber) {
                    HStack {
                        Image(systemName: "wind")
                        Text(monitor.enabled ? s.fan.map { String(format: "%.0f RPM", $0) } ?? "风扇读数不可用" : "已暂停")
                    }
                    Text("CPU 温度与风扇转速")
                }
            }
        }
    }
    private func rate(_ value: Double, symbol: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).foregroundColor(color)
            Text(MetricFormatting.rate(monitor.enabled && s.networkAvailable ? value : nil))
        }.font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
    }
    private func statusCard<C: View>(_ title: String, icon: String, value: String, color: Color, @ViewBuilder content: () -> C) -> some View {
        Button { navigate(.monitor) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    InstrumentIcon(name: icon, color: color, size: 24)
                    Text(title).font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 1)
                    Text(value).font(.system(size: 22, weight: .medium)).monospacedDigit().minimumScaleFactor(0.8).lineLimit(1)
                }
                content().font(.system(size: 10)).foregroundColor(InterfaceStyle.secondary)
            }.frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
                .instrumentSurface(tint: color).contentShape(Rectangle())
        }.buttonStyle(.plain).help("打开系统状态详情")
    }
}
struct QuickPanelSettingsView: View {
    @ObservedObject var preferences: QuickPanelPreferences
    @ObservedObject var shortcuts: ShortcutManager
    @State private var dragType = UTType(mimeType: "application/x-itools-quick-action-" + UUID().uuidString.lowercased())!
    @State private var source: QuickAction?
    @State private var target: QuickAction?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("显示实时状态", isOn: $preferences.showMetrics).toggleStyle(.switch).controlSize(.small)
            HStack { Text("快捷入口").font(.system(size: 14, weight: .semibold)); Spacer(); Button("恢复默认") { preferences.reset() }.font(.system(size: 11)) }
            Text("拖动右侧手柄调整顺序，前五项显示在面板顶部。修改自动保存。").font(.system(size: 11)).foregroundColor(.secondary)
            VStack(spacing: 0) {
                ForEach(preferences.actions) { action in
                    enabledRow(action)
                }
                ForEach(QuickAction.allCases.filter { !preferences.actions.contains($0) }) { action in
                    entry(action).frame(height: 32)
                }
            }
        }.buttonStyle(ToolButtonStyle())
    }

    private func entry(_ action: QuickAction) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { preferences.actions.contains(action) }, set: { preferences.set(action, enabled: $0) })) {
                Label(action.title, systemImage: action.icon).font(.system(size: 12))
            }.help(action.detail)
            ShortcutBadge(keys: shortcuts.badge("quick." + action.rawValue))
            Spacer()
        }
    }

    private func enabledRow(_ action: QuickAction) -> some View {
        let index = preferences.actions.firstIndex(of: action) ?? 0
        let from = source.flatMap { preferences.actions.firstIndex(of: $0) }
        return HStack(spacing: 0) {
            entry(action)
            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                .frame(width: 36, height: 32).contentShape(Rectangle())
                .help("拖动调整顺序")
                .accessibilityLabel("\(action.title)排序")
                .accessibilityValue("第 \(index + 1) 项")
                .accessibilityAdjustableAction { direction in
                    preferences.move(action, to: index + (direction == .increment ? 1 : -1))
                }
                .onDrag {
                    source = action
                    target = nil
                    let provider = NSItemProvider()
                    provider.registerDataRepresentation(forTypeIdentifier: dragType.identifier, visibility: .ownProcess) { reply in
                        reply(Data(action.rawValue.utf8), nil)
                        return nil
                    }
                    return provider
                } preview: {
                    Label(action.title, systemImage: action.icon).padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
        }
        .contentShape(Rectangle())
        .overlay(alignment: (from ?? index) < index ? .bottom : .top) {
            if target == action, let from, from != index {
                Capsule().fill(accent).frame(height: 2).allowsHitTesting(false)
            }
        }
        .onDrop(of: [dragType], delegate: QuickActionDrop(action: action, source: $source, target: $target) { item in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { preferences.move(item, to: index) }
        })
    }
}

private struct QuickActionDrop: DropDelegate {
    let action: QuickAction
    @Binding var source: QuickAction?
    @Binding var target: QuickAction?
    let move: (QuickAction) -> Void

    func dropEntered(info: DropInfo) { target = action }
    func dropExited(info: DropInfo) { if target == action { target = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard let item = source else { return false }
        source = nil
        target = nil
        move(item)
        return true
    }
}
