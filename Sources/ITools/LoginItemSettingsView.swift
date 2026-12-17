import SwiftUI
import AppKit
import IToolsCore

struct LoginItemSettingsView: View {
    @ObservedObject var controller: LoginItemController
    @AppStorage(AppDelegate.showInDockKey) private var showInDock = false
    private var status: String {
        if controller.isUpdating { return "正在更新…" }
        switch controller.state {
        case .disabled: return "未开启"
        case .enabled: return "已开启"
        case .requiresApproval: return "等待系统允许"
        case .unavailable: return "暂时无法读取状态"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                SettingLabel(title: "开机自启动", detail: "登录 Mac 后在后台运行，不弹出主窗口。")
                Spacer()
                if #available(macOS 13.0, *) {
                    Button("管理登录项…") { SystemLoginItem.openSettings() }.controlSize(.small)
                }
                Button { controller.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help("刷新状态").accessibilityLabel("刷新状态").disabled(controller.isUpdating)
                Toggle("开机自启动", isOn: Binding(get: { controller.state.isRegistered }, set: { controller.setEnabled($0) }))
                    .labelsHidden().disabled(controller.isUpdating).help(status).accessibilityValue(status)
            }
            if controller.state == .requiresApproval {
                Text("请在系统设置的「登录项」中允许 iTools 在后台运行，返回后会自动刷新状态。")
                    .font(.system(size: 12)).foregroundColor(.orange)
            } else if controller.state == .unavailable || controller.isUpdating {
                Text(status).font(.system(size: 11)).foregroundColor(.secondary)
            }
            if let error = controller.errorMessage {
                Text(error).font(.system(size: 12)).foregroundColor(.red).textSelection(.enabled)
            }
            Divider()
            HStack {
                SettingLabel(title: "在 Dock 中显示 iTools", detail: "隐藏图标后，仍可从菜单栏打开主窗口。")
                Spacer()
                Toggle("在 Dock 中显示 iTools", isOn: Binding(get: { showInDock }, set: { visible in
                    guard AppDelegate.applyDockVisibility(visible) else {
                        NoticeCenter.shared.report(UserFacingError("无法切换 iTools 的 Dock 图标，请重试。"))
                        return
                    }
                    showInDock = visible
                    NSApp.activate(ignoringOtherApps: true)
                })).labelsHidden()
            }
        }.toggleStyle(.switch)
        .onAppear { controller.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in controller.refresh() }
    }
}
