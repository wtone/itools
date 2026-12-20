import AppKit
import SwiftUI
import IToolsCore

struct MenuBarSettingsView: View {
    @ObservedObject var preferences: MenuBarPreferences
    @ObservedObject var monitor: MonitorService
    @State private var screens = MenuBarDisplayScope.availableScreens
    var restorePosition: (() -> Void)? = nil
    private let metricColumns = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]
    var body: some View {
        SectionBlock(title: "菜单栏显示", detail: "连续指标区 · 内部排序 · 自动保存") {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text("显示范围").fixedSize()
                        Picker("显示范围", selection: Binding(get: { preferences.displaySelection.mode }, set: { preferences.setDisplayMode($0) })) {
                            ForEach(MenuBarDisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 240)
                        Spacer(minLength: 0)
                    }.padding(.trailing, 10)
                    if preferences.displaySelection.mode == .single {
                        HStack(spacing: 8) {
                            Text("显示屏幕").fixedSize()
                            Picker("显示屏幕", selection: Binding(
                                get: { preferences.displaySelection.displayID ?? "primary" },
                                set: { id in preferences.selectDisplay(id: id == "primary" ? nil : id, name: screens.first { $0.id == id }?.name) }
                            )) {
                                Text("跟随系统主显示器").tag("primary")
                                ForEach(screens) { screen in Text(screen.name).tag(screen.id) }
                                if let id = preferences.displaySelection.displayID, !screens.contains(where: { $0.id == id }) {
                                    Text((preferences.displaySelection.displayName ?? "已选屏幕") + "（未连接）").tag(id)
                                }
                            }.labelsHidden()
                        }.padding(.trailing, 10)
                    }
                }.disabled(!MenuBarDisplayScope.isSupported)
                if !MenuBarDisplayScope.isSupported {
                    Text("当前 macOS 会在可用的系统菜单栏显示指标。已保留你的屏幕选择。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                } else if preferences.displaySelection.mode == .single {
                    if let id = preferences.displaySelection.displayID, !screens.contains(where: { $0.id == id }) {
                        Text("选定屏幕未连接，当前临时显示在主屏；重新接入后自动恢复。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    } else {
                        Text("仅在所选屏幕显示，其他屏幕不占位；断开时回退主屏，重新接入后恢复。")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                    }
                } else {
                    Text("在所有具有系统菜单栏的屏幕显示；新增或移除屏幕时自动适配。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
            }.onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                screens = MenuBarDisplayScope.availableScreens
            }
            LazyVGrid(columns: metricColumns, alignment: .leading, spacing: 14) {
                ForEach(MenuBarMetric.allCases) { metric in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(metric.title).font(.system(size: 13, weight: .medium))
                            Text(metric.detail).font(.system(size: 11)).foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Toggle(metric.title, isOn: Binding(
                            get: { preferences.isEnabled(metric) },
                            set: { preferences.set(metric, enabled: $0) }
                        )).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }.padding(.trailing, 10)
                }
            }
            if preferences.enabledMetrics.isEmpty {
                HStack(spacing: 6) {
                    Image(nsImage: .iToolsTemplate).accessibilityHidden(true)
                    Text("全部指标已关闭，菜单栏显示 iTools 的「i」图标。").font(.system(size: 11)).foregroundColor(.secondary)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("显示预览").font(.system(size: 11)).foregroundColor(.secondary)
                        ForEach(preferences.visibleMetrics) { metric in
                            MenuBarMetricPreview(preferences: preferences, metric: metric,
                                reading: .make(metric, snapshot: monitor.snapshot, running: monitor.enabled))
                        }
                    }.padding(10)
                }.background(InterfaceStyle.raised.opacity(0.48)).cornerRadius(9)
                if preferences.enabledMetrics.count > 1 {
                    Text("按 Tab 聚焦预览中的指标，用 ← / → 调整顺序。读屏可用减小或增大动作。")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }
            }
            HStack {
                Text(MenuBarDisplayScope.isSupported ? "默认显示在状态图标区最左侧，自动避开刘海。" : "位置由系统排列，按住 ⌘ 可拖动整个指标区。")
                    .font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
                Button("恢复可见位置") { restorePosition?() }.disabled(restorePosition == nil)
                    .help("重新放置整个指标区，保留开关和内部顺序")
            }
            if !monitor.enabled {
                HStack {
                    Text("系统状态监控已暂停，顶部显示「—」。").font(.system(size: 11)).foregroundColor(.secondary)
                    Button("开启监控") { monitor.enabled = true }
                }
            }
            Text("开启任意指标时隐藏「i」图标，全部关闭后恢复显示。指标始终相邻，可直接拖动或按住 ⌘ 拖动调整内部顺序；开关和重启保留排序。显示范围和目标屏幕自动保存，热插拔不改变指标选择。网速两行左对齐，点击打开快捷面板，右键打开菜单。指标区宽度随开关变化，邻近应用图标只随原生布局平移，排列顺序保持不变。")
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
    }
}

struct MenuBarMetricPreview: View {
    @ObservedObject var preferences: MenuBarPreferences
    let metric: MenuBarMetric
    let reading: MenuBarReading
    var announce: (String) -> Void = { message in
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func adjust(_ direction: AccessibilityAdjustmentDirection) {
        let visible = preferences.visibleMetrics
        guard let index = visible.firstIndex(of: metric) else { return }
        let target = index + (direction == .increment ? 1 : -1)
        guard visible.indices.contains(target) else { return }
        preferences.move(metric, to: visible[target])
        announce("\(metric.title)，第 \(target + 1) 项，共 \(visible.count) 项")
    }

    func moveCommand(_ direction: MoveCommandDirection) {
        if direction == .left { adjust(.decrement) }
        if direction == .right { adjust(.increment) }
    }

    var body: some View {
        let visible = preferences.visibleMetrics
        let index = visible.firstIndex(of: metric) ?? 0
        let position = "第 \(index + 1) 项，共 \(visible.count) 项"
        VStack(spacing: 6) {
            VStack(spacing: 4) {
                Image(nsImage: MenuBarMonitor.image(for: reading, width: MenuBarMonitor.imageWidth(for: metric), metric: metric))
                    .renderingMode(.template).foregroundColor(.primary)
                    .frame(width: MenuBarMonitor.imageWidth(for: metric), height: 22)
                Text("\(index + 1) · \(metric.title)").font(.system(size: 11, weight: .medium)).fixedSize()
            }
            .focusable(visible.count > 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(metric.title)
            .accessibilityValue("\(position)，\(reading.top)，\(reading.bottom)")
            .accessibilityAdjustableAction { adjust($0) }
            .help(reading.tooltip)
            if visible.count > 1 {
                HStack(spacing: 8) {
                    Button("前移") { adjust(.decrement) }.disabled(index == 0)
                        .accessibilityLabel("\(metric.title)前移").accessibilityValue(position)
                    Button("后移") { adjust(.increment) }.disabled(index == visible.count - 1)
                        .accessibilityLabel("\(metric.title)后移").accessibilityValue(position)
                }.buttonStyle(.borderless).font(.system(size: 12))
            }
        }
        .padding(6).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
        .onMoveCommand { moveCommand($0) }
    }
}
