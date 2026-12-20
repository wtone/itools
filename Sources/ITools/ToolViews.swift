import SwiftUI
import AppKit
import IToolsCore
import AVFoundation
import CoreImage

struct FilesPage: View {
    @ObservedObject var service: FileService
    @ObservedObject var menuPreferences: FinderMenuPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 23) {
            HStack {
                Button { service.choose() } label: { Label("选择文件或文件夹…", systemImage: "folder") }.buttonStyle(ToolButtonStyle()).disabled(service.working)
                Spacer()
                FinderMenuSettingsButton(preferences: menuPreferences)
                if service.working { ProgressView().controlSize(.small) }
            }
            FinderExtensionRow(preferences: menuPreferences)
                .onAppear { menuPreferences.refreshExtension(); service.refreshFavorites() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    menuPreferences.refreshExtension()
                    service.refreshFavorites()
                }
            if service.selection.isEmpty {
                EmptyState(icon: "folder.badge.gearshape", title: "让文件少绕路", detail: "选择文件或文件夹后，就能在这里使用下方工具。")
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(service.selection.prefix(12)), id: \.self) { url in
                        HStack(spacing: 9) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                            Text(url.path).font(.system(size: 12)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        }
                    }
                    if service.selection.count > 12 { Text("以及另外 \(service.selection.count-12) 项").font(.system(size: 11)).foregroundColor(.secondary) }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).instrumentSurface(radius: 12)
            }
            if let prompt = service.pendingActionPrompt {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("访达请求：\(service.pendingActionTitle)").font(.system(size: 12))
                        Text(prompt).font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("确认并执行") { service.executePending() }.disabled(service.working)
                    Button("取消") { service.pendingFinderAction = nil }
                }
            }
            SectionBlock(title: "iTools 访达工具", detail: "可将常用操作放到 Finder 一级右键菜单，其余保留在子菜单") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                    ForEach(FinderActions.groups, id: \.title) { group in
                        Menu {
                            ForEach(group.actions, id: \.id) { action in
                                Button(action.title) { service.performAction(action.id) }
                                    .disabled(action.requiresPaths && service.selection.isEmpty)
                            }
                        } label: { Label(group.title, systemImage: group.icon) }
                        .disabled(service.selection.isEmpty && group.actions.allSatisfy(\.requiresPaths))
                    }
                }.disabled(service.working)
                let scope = service.scanScope
                HStack(alignment: .top) {
                    Button(scope.title) { service.scanDisk(preview: scope) }
                        .disabled(service.working || scope.roots.isEmpty)
                    Text(scope.detail).font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Text("压缩包括 ZIP / 7z、AES 加密和完整性校验。密码仅保留至退出应用。")
                    .font(.system(size: 11)).foregroundColor(.secondary)
            }
            if !service.scanSummary.isEmpty {
                SectionBlock(title: "磁盘扫描", detail: "包含隐藏文件，不跟随符号链接；按逻辑大小排序，硬链接逐项计数") {
                    HStack {
                        Text(service.scanSummary).font(.system(size: 12)).textSelection(.enabled)
                        Spacer()
                        if service.scanCancellation != nil { Button("停止扫描") { service.scanCancellation?.cancel() } }
                    }
                    ForEach(Array(service.scanEntries.prefix(100))) { entry in
                        HStack {
                            Button(entry.url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(entry.files) 个文件").foregroundColor(.secondary)
                            Text(bytes(entry.bytes)).monospacedDigit().frame(width: 90, alignment: .trailing)
                        }.font(.system(size: 12))
                    }
                    if service.scanEntries.count > 100 { Text("显示最大的 100 项；统计包含全部项目。").font(.caption) }
                }
            }
            Divider()
            SectionBlock(title: "新建文件", detail: "选择文件夹后新建，或在对话框中选择位置") {
                HStack {
                    ForEach(["txt", "md", "json", "html", "rtf", "csv", "xml"], id: \.self) { ext in Button(ext.uppercased()) { service.createFile(ext: ext) } }
                    Spacer(); Button("导入模板…") { service.importTemplate() }
                }
                if !service.templates.isEmpty {
                    ForEach(service.templates, id: \.self) { template in
                        Button { service.createFile(template: template) } label: { Label(template.lastPathComponent, systemImage: "doc.badge.plus") }
                    }
                }
                Text("Word、Excel、PPT、Pages 等格式可导入真实空白文档作为模板，保留原格式结构。").font(.system(size: 11)).foregroundColor(.secondary)
            }
            SectionBlock(title: "常用文件夹") {
                HStack { Button("添加文件夹…") { service.addFavorite() }; Spacer() }
                ForEach(service.favorites, id: \.self) { folder in
                    HStack {
                        Button(folder.lastPathComponent) { NSWorkspace.shared.open(folder) }
                        Text(folder.path).lineLimit(1).truncationMode(.middle).font(.system(size: 11)).foregroundColor(.secondary)
                        Spacer()
                        Button("选中此文件夹") { service.selection = [folder] }
                            .disabled(service.working)
                            .help("替换当前选择。复制或移动时仍会单独选择目的地。")
                        Button { service.removeFavorite(folder) } label: { Image(systemName: "minus.circle") }
                    }
                }
            }
            if !service.result.isEmpty {
                Text(service.result).font(.system(size: 12)).textSelection(.enabled).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading).instrumentSurface(radius: 10)
            }
        }
    }
}
struct MonitorPage: View {
    @ObservedObject var service: MonitorService
    @ObservedObject var menuPreferences: MenuBarPreferences
    var restoreMenuPosition: (() -> Void)? = nil
    private var snapshot: MonitorSnapshot { service.snapshot }
    var cpuValue: String {
        snapshot.cpu.map { String(format: "%.1f%%", $0) } ?? (service.enabled ? snapshot.cpuReading : "—")
    }
    var memoryValue: String {
        snapshot.memoryPercent.map { String(format: "%.1f%%", $0) } ?? (service.enabled ? "不可用" : "—")
    }
    var diskValue: String {
        service.enabled || snapshot.diskPercent != nil ? snapshot.diskFreeReading : "—"
    }
    func rate(_ value: Double) -> String {
        if let status = snapshot.networkStatus { return service.enabled ? status : "—" }
        return MetricFormatting.rate(value)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            MenuBarSettingsView(preferences: menuPreferences, monitor: service, restorePosition: restoreMenuPosition)
            HStack {
                Label(service.enabled ? "正在观察这台 Mac" : "监控已暂停，显示最后一次读数", systemImage: service.enabled ? "circle.fill" : "pause.circle").font(.system(size: 12)).foregroundColor(service.enabled ? .green : .secondary)
                Spacer(); Toggle("状态监控", isOn: $service.enabled).toggleStyle(.switch).controlSize(.small)
            }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        MetricView(title: "CPU", value: cpuValue, detail: "所有核心的平均负载")
                        InstrumentIcon(name: "cpu", size: 42)
                    }
                    HistoryChart(values: service.cpuHistory, color: accent).frame(height: 105)
                }.padding(20).instrumentSurface(tint: accent)
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        MetricView(title: "内存", value: memoryValue,
                                   detail: snapshot.memoryPercent != nil ? "\(bytes(snapshot.memoryUsed)) / \(bytes(snapshot.memoryTotal))" : "暂无读数")
                        InstrumentIcon(name: "memorychip", color: InterfaceStyle.cyan, size: 42)
                    }
                    HistoryChart(values: service.memoryHistory, color: InterfaceStyle.cyan).frame(height: 105)
                }.padding(20).instrumentSurface(tint: InterfaceStyle.cyan)
            }
            HStack {
                Text(service.enabled ? "本轮最近 2 分钟" : "暂停前的曲线")
                Spacer()
                Text(service.enabled ? "每 2 秒采样，传感器每 10 秒读取" : "重新开启后从新样本开始")
            }.font(.system(size: 10)).foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 25) {
                    InstrumentIcon(name: "rectangle.3.offgrid", color: InterfaceStyle.violet, size: 42)
                    MetricView(title: "GPU 使用率", value: MetricFormatting.percent(snapshot.gpu),
                               detail: snapshot.gpuDevices.isEmpty ? "当前驱动未提供读数" : snapshot.gpuDevices.joined(separator: " / "))
                    HistoryChart(values: service.gpuHistory, color: InterfaceStyle.violet).frame(width: 200, height: 65)
                }
                Text("多显卡的菜单栏读数取当前最高使用率；不支持的驱动显示「—」。").font(.system(size: 11)).foregroundColor(.secondary)
            }.padding(20).instrumentSurface(tint: InterfaceStyle.violet)
            SectionBlock(title: "硬件与存储") {
                HStack(spacing: 25) {
                    MetricView(title: "CPU 温度", value: snapshot.cpuTemperature.map { String(format: "%.1f°C", $0) } ?? "不可用", detail: snapshot.cpuTemperature == nil ? "暂未读到温度" : snapshot.cpuTemperatureIsCoreMaximum ? "核心最高温度 · SMC 只读" : "SMC · 只读")
                    MetricView(title: "风扇", value: snapshot.fan.map { String(format: "%.0f", $0) } ?? "不可用", detail: "RPM" + (snapshot.fan2.map { String(format: " · 第二风扇 %.0f", $0) } ?? ""))
                    MetricView(title: "磁盘可用", value: diskValue,
                               detail: snapshot.diskPercent != nil ? "总容量 " + bytes(snapshot.diskTotal) : "暂无读数")
                }
            }
            SectionBlock(title: "网络与交换空间") {
                HStack(spacing: 25) {
                    MetricView(title: "下载速率", value: rate(snapshot.download), detail: "物理网络接口汇总")
                    MetricView(title: "上传速率", value: rate(snapshot.upload), detail: "排除回环与 VPN 重复计数")
                    MetricView(title: "交换空间", value: bytes(snapshot.swap), detail: "系统实际使用")
                }
            }
            SectionBlock(title: "电池与运行时间") {
                HStack(spacing: 25) {
                    MetricView(title: snapshot.charging ? "电池 · 正在充电" : "电池电量", value: snapshot.battery.map { String(format: "%.0f%%", $0) } ?? "无电池", detail: snapshot.batteryTemperature.map { String(format: "温度 %.1f°C", $0) } ?? "温度不可用")
                    MetricView(title: "电池健康", value: snapshot.batteryHealth.map { String(format: "%.0f%%", $0) } ?? "不可用", detail: snapshot.batteryCycles.map { "循环 \($0) 次" } ?? "循环次数不可用")
                    MetricView(title: "开机时间", value: "\(Int(snapshot.uptime)/3600) 小时", detail: "\(Int(snapshot.uptime)/86400) 天 \(Int(snapshot.uptime)%86400/3600) 小时")
                }
                Text("温度与风扇传感器因机型而异。内存统计包括活跃、系统固定占用和压缩内存，扣除可清除页；可能与活动监视器不同。")
                    .font(.system(size: 11)).foregroundColor(.secondary)
                Button("打开活动监视器") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) }
            }
        }
    }
}
struct HistoryChart: View {
    let values: [Double]
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            let samples = Array(values.suffix(60))
            let points = samples.enumerated().map { index, value in
                CGPoint(x: Double(60 - samples.count + index) / 59 * proxy.size.width,
                        y: (1 - min(100, max(0, value.isFinite ? value : 0)) / 100) * proxy.size.height)
            }
            ZStack {
                Path { p in
                    for level in [0.0, 0.5, 1.0] {
                        let y = proxy.size.height * level
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                }.stroke(InterfaceStyle.border.opacity(0.65), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                if let first = points.first, let last = points.last {
                    Path { p in
                        p.move(to: CGPoint(x: first.x, y: proxy.size.height))
                        for point in points { p.addLine(to: point) }
                        p.addLine(to: CGPoint(x: last.x, y: proxy.size.height)); p.closeSubpath()
                    }.fill(LinearGradient(colors: [color.opacity(0.25), color.opacity(0.025)], startPoint: .top, endPoint: .bottom))
                    Path { p in p.addLines(points) }.stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    Circle().fill(color).frame(width: 4, height: 4).position(last)
                }
            }
        }.accessibilityLabel("最近两分钟使用率曲线")
    }
}
struct UtilitiesDraft {
    var link = ""
    var qrText = ""
    var qrImage: NSImage?
}

struct UtilitiesPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var awake: AwakeService
    @State private var minutes = 30
    @State private var displayAwake = false
    @AppStorage("scratchpad") private var note = ""
    @Binding var draft: UtilitiesDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            SectionBlock(title: "窗口布局", detail: "悬停预览，单击调整上一个应用窗口，Esc 取消预览") {
                HStack(spacing: 10) {
                    Button { model.windows.showLayoutPicker() } label: {
                        Label("窗口分屏", systemImage: "rectangle.split.2x1")
                    }.buttonStyle(.borderedProminent)
                    ShortcutBadge(keys: model.shortcuts.hint("quick.splitScreen"))
                    Text("悬停或用方向键预览，点击或按回车确认，也可按数字直接分屏。")
                        .font(.system(size: 12)).foregroundColor(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(WindowLayout.allCases) { layout in
                        WindowLayoutButton(layout: layout, service: model.windows) { model.windows.apply(layout) }
                    }
                    WindowLayoutButton(layout: nil, service: model.windows) { model.windows.restore() }
                }
                HStack { Text("窗口工具需要辅助功能权限。").font(.system(size: 11)).foregroundColor(.secondary); Button("查看 / 设置窗口快捷键") { model.showShortcutSettings?(.windows) } }
            }.id("utility.layout")
            SectionBlock(title: "保持唤醒", detail: awake.active ? "运行中" : "未开启") {
                HStack {
                    if awake.active {
                        Text(awake.deadlineLabel).monospacedDigit()
                        Toggle("同时保持屏幕亮起", isOn: Binding(get: { awake.keepsDisplay }, set: awake.setDisplayAwake))
                    } else {
                        Picker("时长", selection: $minutes) { Text("30 分钟").tag(30); Text("1 小时").tag(60); Text("2 小时").tag(120); Text("直到关闭").tag(0) }.frame(width: 180)
                        Toggle("同时保持屏幕亮起", isOn: $displayAwake)
                    }
                    Spacer()
                    Button(awake.active ? "停止防休眠" : "开始防休眠") { if awake.active { awake.stop() } else { awake.start(minutes: minutes, keepDisplay: displayAwake) } }
                }
                Text("保持系统处于唤醒状态；合盖、关机或主动睡眠仍由 macOS 决定。").font(.system(size: 11)).foregroundColor(.secondary)
            }
            SectionBlock(title: "临时便笺", detail: "自动保存到本机") {
                TextEditor(text: $note).font(.system(size: 13)).frame(height: 135).border(Color.secondary.opacity(0.2))
                HStack {
                    Button("复制内容") { copyText(note) }
                    Button("导出…") { if let url = Panels.save(name: "便笺.txt", types: ["txt"]) { NoticeCenter.shared.perform { try note.write(to: url, atomically: true, encoding: .utf8) } } }
                    Spacer()
                    Button("清空…") { if Panels.confirm("清空便笺？", detail: "请先复制或导出需要的内容。", action: "清空") { note = "" } }
                }
            }.id("utility.note")
            SectionBlock(title: "清理链接") {
                HStack {
                    TextField("粘贴包含跟踪参数的网页链接", text: $draft.link).textFieldStyle(.roundedBorder)
                    Button("清理并复制") { draft.link = LinkTools.clean(draft.link); copyText(draft.link) }.disabled(draft.link.isEmpty)
                }
                Text("只删除 utm_*、fbclid 等常见跟踪参数，保留业务参数。").font(.system(size: 11)).foregroundColor(.secondary)
            }.id("utility.link")
            SectionBlock(title: "文字转二维码", detail: "本地生成") {
                HStack {
                    TextField("文字或链接", text: $draft.qrText).textFieldStyle(.roundedBorder).onChange(of: draft.qrText) { _ in draft.qrImage = nil }
                    Button("生成") {
                        NoticeCenter.shared.perform { draft.qrImage = try QRCodeRenderer.image(text: draft.qrText) }
                    }.disabled(draft.qrText.isEmpty || draft.qrText.utf8.count > 2000)
                }
                Text("\(draft.qrText.utf8.count) / 2000 字节 · 修改内容后请重新生成")
                    .font(.system(size: 11)).foregroundColor(draft.qrText.utf8.count > 2000 ? .red : .secondary)
                if let image = draft.qrImage {
                    HStack {
                        Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(width: 170, height: 170)
                        Button("复制二维码") {
                            guard let data = image.png else { NoticeCenter.shared.report(UserFacingError("二维码编码失败。")); return }
                            NSPasteboard.general.clearContents()
                            if NSPasteboard.general.setData(data, forType: .png) { NoticeCenter.shared.success("已复制二维码") }
                            else { NoticeCenter.shared.report(UserFacingError("未能复制二维码，请重试。")) }
                        }
                        Button("保存…") { if let url = Panels.save(name: "二维码.png", types: ["png"]) { NoticeCenter.shared.perform { guard let data = image.png else { throw UserFacingError("二维码编码失败。") }; try data.write(to: url, options: .atomic); NoticeCenter.shared.success("二维码已保存") } } }
                    }
                }
            }.id("utility.qr")
        }
    }
}
enum SettingsTopic: String, CaseIterable {
    case general = "启动与外观", shortcuts = "快捷操作", modules = "功能模块"
    case clipboard = "剪贴板面板", history = "历史与隐私", finder = "访达菜单"
    case access = "系统权限", guide = "功能说明"

    var icon: String {
        switch self {
        case .general: return "power"
        case .shortcuts: return "command"
        case .modules: return "square.grid.2x2"
        case .clipboard: return "doc.on.clipboard"
        case .history: return "clock.arrow.circlepath"
        case .finder: return "folder"
        case .access: return "hand.raised"
        case .guide: return "book"
        }
    }

    var color: Color {
        switch self {
        case .general, .finder: return InterfaceStyle.amber
        case .shortcuts, .guide: return accent
        case .modules, .history: return InterfaceStyle.violet
        case .clipboard: return InterfaceStyle.pink
        case .access: return InterfaceStyle.cyan
        }
    }
}

private struct SettingsPositions: PreferenceKey {
    static var defaultValue: [SettingsTopic: CGFloat] = [:]
    static func reduce(value: inout [SettingsTopic: CGFloat], nextValue: () -> [SettingsTopic: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct SettingsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clipboard: ClipboardService
    @ObservedObject var monitor: MonitorService
    @ObservedObject var shortcuts: ShortcutManager
    @ObservedObject var recorder: RecordingService
    @ObservedObject private var permissions = PermissionCenter.shared
    @AppStorage("appearance") private var appearance = "system"
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.isEnabled) private var enabled
    @State private var current = SettingsTopic.general
    @State private var finderVisible = false

    var body: some View {
        ScrollViewReader { proxy in
            HStack(alignment: .top, spacing: 10) {
                GeometryReader { viewport in
                    GlassScrollView(softIndicators: true) {
                        VStack(spacing: 8) {
                            ForEach(SettingsTopic.allCases, id: \.self) { topic in
                                card(topic)
                                    .padding(.top, 8)
                                    .frame(minHeight: topic == .guide ? viewport.size.height : nil, alignment: .top)
                                    .background(GeometryReader { geo in
                                        Color.clear.preference(key: SettingsPositions.self,
                                            value: [topic: geo.frame(in: .named("settings")).minY])
                                    })
                                    .id(topic)
                            }
                        }.padding(.leading, 30).padding(.trailing, 10).padding(.bottom, 12)
                    }
                    .coordinateSpace(name: "settings")
                    .onPreferenceChange(SettingsPositions.self) { positions in
                        current = SettingsTopic.allCases.last { (positions[$0] ?? .infinity) <= 16 } ?? .general
                        if !finderVisible, let y = positions[.finder], y < viewport.size.height {
                            finderVisible = true
                        }
                    }
                }
                VStack(spacing: 0) {
                    ForEach(SettingsTopic.allCases, id: \.self) { topic in
                        indexButton(topic, proxy: proxy)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 4.5)
                .frame(width: 123).instrumentSurface(radius: 13)
                .padding(.trailing, 18).padding(.top, 8)
            }
            .task(id: model.requestedSettingsTopic) {
                guard let topic = model.requestedSettingsTopic else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(topic, anchor: .top)
                current = topic
                model.requestedSettingsTopic = nil
            }
        }
        .task(id: finderVisible) {
            if finderVisible { await model.finderMenu.refreshExtensionForDisplay() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if finderVisible { model.finderMenu.refreshExtension() }
        }
    }

    private func refreshPermissions() {
        permissions.refresh()
        model.finderMenu.refreshExtension()
    }

    private func indexButton(_ topic: SettingsTopic, proxy: ScrollViewProxy) -> some View {
        let active = current == topic
        let locate = {
            current = topic
            proxy.scrollTo(topic, anchor: .top)
        }
        return Button(action: locate) {
            HStack(spacing: 7) {
                Image(systemName: topic.icon).frame(width: 16)
                Text(topic.rawValue).lineLimit(1)
            }
            .font(.system(size: 12, weight: active ? .semibold : .regular))
            .foregroundColor(active ? accent : InterfaceStyle.text)
            .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(active ? accent.opacity(0.13) : .clear))
            .padding(.vertical, 1.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            guard inside, enabled, activeState == .key, HoverTraversal.activeWindow != nil else { return }
            locate()
        }
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    private func card(_ topic: SettingsTopic) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                InstrumentIcon(name: topic.icon, color: topic.color, size: 25)
                Text(topic.rawValue).font(.system(size: 15, weight: .semibold))
                Spacer()
                if topic == .access {
                    Button { refreshPermissions() } label: {
                        Label("重新检测", systemImage: "arrow.clockwise")
                    }.controlSize(.small)
                }
            }
            switch topic {
            case .general:
                LoginItemSettingsView(controller: model.loginItem)
                Divider()
                HStack {
                    Text("界面主题")
                    Spacer()
                    Picker("界面主题", selection: $appearance) {
                        Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark")
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 228)
                    .onChange(of: appearance) { value in
                        NSApp.appearance = value == "system" ? nil : NSAppearance(named: value == "dark" ? .darkAqua : .aqua)
                    }
                }
                Divider()
                HStack {
                    SettingLabel(title: "软件更新", detail: AppUpdateWindow.shared.currentBuild)
                    Spacer()
                    Button("复制版本信息") { AppUpdateWindow.shared.copyBuildInfo() }
                    Button("检查更新…") { AppUpdateWindow.shared.show() }
                }
            case .shortcuts: shortcutOptions
            case .modules: moduleOptions
            case .clipboard:
                ClipboardPanelSettingsView(preferences: model.clipboardPanel, shortcuts: shortcuts,
                    open: { model.showClipboard?($0) })
            case .history: historyOptions
            case .finder:
                finderAccess
                Divider()
                HStack {
                    FinderMenuSelectionSummary(preferences: model.finderMenu)
                    Spacer()
                    FinderMenuSettingsButton(preferences: model.finderMenu)
                }
                Text("勾选的操作直接显示在访达右键菜单，其余操作保留在「iTools 访达工具」子菜单。")
                    .font(.system(size: 12)).foregroundColor(.secondary)
            case .access: permissionOptions
            case .guide:
                ForEach(CapabilityCatalog.all) { capability in
                    HStack(alignment: .top, spacing: 10) {
                        Text(capability.state.rawValue).font(.system(size: 11, weight: .medium))
                            .foregroundColor(capability.state == .builtIn ? .green : .secondary)
                            .frame(width: 46, alignment: .leading)
                        SettingLabel(title: capability.title, detail: capability.note)
                    }
                }
            }
        }.font(.system(size: 13)).padding(17)
            .frame(maxWidth: .infinity, alignment: .leading).instrumentSurface(radius: 15)
    }

    @ViewBuilder private var shortcutOptions: some View {
        HStack {
            SettingLabel(title: "快捷键与操作指南", detail: "修改后自动保存，重复的组合会提示。", keys: shortcuts.hint("app.guide"))
            Spacer()
            Button("查看与编辑…") { model.showShortcutSettings?(nil) }
        }
        Divider()
        HStack {
            SettingLabel(title: "顶部快捷面板", detail: "左键打开面板，右键打开文字菜单。", keys: shortcuts.hint("app.toolbox"))
            Spacer()
            Button("打开面板") { model.showToolbox?() }
        }
        HoverDisclosure(title: "自定义面板入口与排序") {
            QuickPanelSettingsView(preferences: model.quickPanel, shortcuts: shortcuts).padding(.top, 12)
        }
    }

    private var moduleOptions: some View {
        VStack(spacing: 10) {
            module("截图与标注", enabled: $model.captureEnabled, action: "区域截图", command: "quick.screenshot")
                .disabled(model.capture.busy)
            module("录屏与录音", enabled: $model.recordingEnabled, action: "打开录制", command: "quick.recording")
                .disabled(recorder.isActive || recorder.converting)
            module("剪贴板历史", enabled: $clipboard.enabled, action: "记录开关", command: "clipboard.record")
            module("访达与文件工具", enabled: $model.filesEnabled, action: "打开访达工具", command: "quick.files")
            module("系统状态监控", enabled: $monitor.enabled, action: "监控开关", command: "monitor.toggle")
            Text("关闭剪贴板历史或系统监控后，将停止记录或采样。").font(.system(size: 11))
                .foregroundColor(InterfaceStyle.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func module(_ title: String, enabled: Binding<Bool>, action: String, command: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let keys = shortcuts.hint(command) {
                Text(action).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                ShortcutBadge(keys: keys)
            }
            Toggle(title, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small).padding(.leading, 5)
        }
    }

    @ViewBuilder private var historyOptions: some View {
        HStack(spacing: 20) {
            Picker("最多保存", selection: $clipboard.ruleDraft.maxCount) {
                Text("100 项").tag(100); Text("300 项").tag(300); Text("1000 项").tag(1000)
            }
            Picker("保留时间", selection: $clipboard.ruleDraft.retentionDays) {
                Text("7 天").tag(7); Text("30 天").tag(30); Text("90 天").tag(90)
            }
        }
        ClipboardExclusions(rules: $clipboard.ruleDraft)
        if clipboard.rules != clipboard.ruleDraft {
            let count = clipboard.removalCount
            Text(count > 0 ? "保存后将清理 \(count) 条记录，收藏不受影响。" : "尚未保存，当前修改不会清理记录。")
                .font(.system(size: 12)).foregroundColor(count > 0 ? .orange : .secondary)
        }
        Text("单项上限 10 MB，历史容量 100 MB，收藏也占用额度。历史以未加密的 JSON 文件保存在这台 Mac 上，导出备份也可能包含私人内容。")
            .font(.system(size: 11)).foregroundColor(.secondary)
        HStack {
            Button("打开数据文件夹") {
                NoticeCenter.shared.perform {
                    try FileManager.default.createDirectory(at: Storage.root, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(Storage.root)
                }
            }
            Spacer()
            Button("还原") { clipboard.ruleDraft = clipboard.rules }.disabled(clipboard.rules == clipboard.ruleDraft)
            Button("保存规则") {
                clipboard.saveSettings { count in
                    Panels.confirm("保存规则并清理 \(count) 条记录？", detail: "清理后无法撤销。收藏和原始文件会保留。", action: "保存并清理")
                }
            }.buttonStyle(.borderedProminent).disabled(clipboard.rules == clipboard.ruleDraft)
        }
    }

    private var finderAccess: some View {
        FinderExtensionRow(preferences: model.finderMenu, showDisabledModule: model.filesEnabled ? nil : {
            model.requestedSettingsTopic = .modules
        })
    }

    private var permissionOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            SigningStatusView(diagnostics: permissions.signing, application: Bundle.main.bundleURL, restart: permissions.relaunch)
            PermissionRow(title: "截图、屏幕取字与录屏", detail: "「\(PermissionKind.screen.systemTitle)」允许读取画面。截图无需麦克风。", allowed: permissions.screen, actionTitle: permissions.screen ? nil : "去开启") {
                permissions.show(.screen, openIfNeeded: true)
            }
            PermissionRow(title: "分屏与窗口布局", detail: "「辅助功能」允许移动窗口、调整大小和识别控件。", allowed: permissions.accessibility, actionTitle: permissions.accessibility ? nil : "去开启") {
                permissions.show(.accessibility, openIfNeeded: true)
            }
            PermissionRow(title: "双击直接粘贴", detail: permissions.accessibility && !permissions.eventPosting
                          ? "窗口控制已开启，发送按键尚未生效。可先单击复制，再按 ⌘V。"
                          : "需要「辅助功能」和发送按键权限。也可单击复制后手动按 ⌘V。",
                          allowed: permissions.accessibility && permissions.eventPosting, actionTitle: permissions.accessibility ? nil : "去开启") {
                permissions.show(.accessibility, operation: PermissionReturn.clipboard.operation, next: .clipboard, openIfNeeded: true)
            }
            PermissionRow(title: "录音与录制旁白", detail: "「麦克风」用于音频输入。只录画面可关闭音频。",
                          allowed: permissions.microphone == .authorized,
                          status: permissions.microphone == .restricted ? "受限制" : permissions.microphone == .notDetermined ? "未请求" : nil) {
                permissions.show(.microphone)
            }
            PermissionRow(title: "切换外观、Dock 或清空废纸篓", detail: "「自动化」在第一次操作时询问，只允许对应的应用。", allowed: nil) { permissions.show(.automation) }
            finderAccess
            Divider()
            Text("从系统设置返回后会自动检测。若开关已打开仍未生效，请核对应用路径并重启。仍有问题时，点对应行查看授权指引。")
                .font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingLabel: View {
    let title: String
    var detail = ""
    var keys: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Text(title).font(.system(size: 13, weight: .medium))
                ShortcutBadge(keys: keys)
            }
            if !detail.isEmpty {
                Text(detail).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PermissionRow: View {
    let title: String; let detail: String; let allowed: Bool?
    var status: String? = nil
    var actionTitle: String? = nil
    let action: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: allowed == nil ? "info.circle" : allowed == true ? "checkmark.circle.fill" : "circle")
                .foregroundColor(allowed == true ? .green : .secondary)
            SettingLabel(title: title, detail: detail)
            Spacer()
            Text(status ?? (allowed == nil ? "按操作询问" : allowed == true ? "已开启" : "未开启"))
                .font(.system(size: 11)).foregroundColor(allowed == true ? InterfaceStyle.green : InterfaceStyle.secondary)
                .fixedSize()
            Button(actionTitle ?? (allowed == nil ? "授权说明" : allowed == true ? "查看详情" : "如何开启"), action: action)
                .fixedSize()
        }
    }
}
