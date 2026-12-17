import SwiftUI
import AppKit
import IToolsCore
import FinderSync
import AVFoundation

let accent = Color(NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 0.43, green: 0.64, blue: 1, alpha: 1)
        : NSColor(srgbRed: 0.15, green: 0.36, blue: 0.80, alpha: 1)
})
struct ToolButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size == .small ? 11 : 12))
            .foregroundColor(InterfaceStyle.text)
            .padding(.horizontal, 11).padding(.vertical, size == .small ? 4 : 6)
            .background(configuration.isPressed ? accent.opacity(0.20) : hovering && enabled ? accent.opacity(0.10) : InterfaceStyle.raised.opacity(reduceTransparency ? 1 : scheme == .dark ? 0.24 : 0.36))
            .cornerRadius(7)
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(InterfaceStyle.border.opacity(hovering && enabled ? 0.55 : 0.28), lineWidth: 0.6))
            .shadow(color: .black.opacity(configuration.isPressed ? 0 : 0.025), radius: 1, y: 1)
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}
struct ShortcutBadge: View {
    let keys: String?
    var body: some View {
        if let keys = keys {
            Text(keys)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}
struct RootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var notices = NoticeCenter.shared
    var body: some View {
        HStack(spacing: 0) {
            MainSidebar(model: model, shortcuts: model.shortcuts)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(model.page.rawValue).font(.system(size: 22, weight: .semibold))
                    Text(model.page.subtitle).font(.system(size: 12)).foregroundColor(InterfaceStyle.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 30).padding(.top, 42).padding(.bottom, 18)
                ZStack(alignment: .topLeading) {
                    workspace.id(model.page)
                        .transition(.asymmetric(insertion: .offset(x: 8), removal: .identity))
                }
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
                HStack(spacing: 7) {
                    Image(systemName: "info.circle").foregroundColor(InterfaceStyle.cyan)
                    Text(notices.message).help(notices.message).lineLimit(1).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                    Spacer()
                    Image(systemName: "lock.shield").font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                }.padding(.horizontal, 22).padding(.vertical, 10).background(InterfaceStyle.surface.opacity(0.10))
            }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundColor(InterfaceStyle.text)
        }.background(FrostedBackground())
            .overlay(alignment: .top) { WindowDragStrip().frame(height: 30) }
            .ignoresSafeArea()
            .frame(minWidth: 970, minHeight: 680).accentColor(accent).buttonStyle(ToolButtonStyle())
            .alert("操作未完成", isPresented: Binding(get: { notices.error != nil }, set: { if !$0 { notices.error = nil } })) {
                Button("知道了", role: .cancel) { notices.error = nil }
            } message: { Text(notices.error ?? "") }
    }

    @ViewBuilder private var workspace: some View {
        if model.page == .settings {
            SettingsPage(model: model, clipboard: model.clipboard, monitor: model.monitor, shortcuts: model.shortcuts)
        } else {
            ScrollViewReader { proxy in
                GlassScrollView(softIndicators: true) {
                    Group {
                        switch model.page {
                        case .overview: OverviewView(model: model, monitor: model.monitor, clipboard: model.clipboard)
                        case .capture:
                            if model.captureEnabled { CapturePage(capture: model.capture, recorder: model.recorder, shortcuts: model.shortcuts) }
                            else { DisabledView(title: "截图模块已关闭") }
                        case .clipboard: ClipboardPage(service: model.clipboard, shortcuts: model.shortcuts, showPanel: { model.showClipboard?(false) })
                        case .files:
                            if model.filesEnabled { FilesPage(service: model.files, menuPreferences: model.finderMenu) }
                            else { DisabledView(title: "访达模块已关闭") }
                        case .monitor: MonitorPage(service: model.monitor, menuPreferences: model.menuBar, restoreMenuPosition: model.resetMenuBarPosition)
                        case .utilities: UtilitiesPage(model: model, awake: model.awake)
                        case .settings: EmptyView()
                        }
                    }.padding(.horizontal, 30).padding(.top, 8).padding(.bottom, 26).frame(maxWidth: .infinity, alignment: .leading).environment(\.workspaceSections, true)
                }
                .task(id: model.utilityAnchor) {
                    guard model.page == .utilities, !model.utilityAnchor.isEmpty else { return }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if !Task.isCancelled { proxy.scrollTo(model.utilityAnchor, anchor: .top) }
                }
            }
        }
    }
}

struct HoverNavigation: ViewModifier {
    let select: () -> Void
    @State private var inside = false

    func body(content: Content) -> some View {
        content.onHover { inside = $0 }
            .task(id: inside) {
                guard inside else { return }
                try? await Task.sleep(nanoseconds: 145_000_000)
                guard !Task.isCancelled, NSEvent.pressedMouseButtons == 0,
                      let window = NSApp.keyWindow, window.identifier == AppDelegate.mainWindowID,
                      window.attachedSheet == nil, (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
                select()
            }
    }
}
private struct MainSidebar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var shortcuts: ShortcutManager
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    private func select(_ page: ToolPage) {
        guard model.page != page else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.17)) { model.page = page }
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 11) {
                InstrumentIcon(name: "square.stack.3d.up.fill", color: InterfaceStyle.cyan, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("iTools").font(.system(size: 20, weight: .semibold))
                    Text("v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"))
                        .font(.system(size: 11)).foregroundColor(.white.opacity(0.65))
                }
                Spacer()
            }.foregroundColor(.white).padding(.horizontal, 22).padding(.top, 42).padding(.bottom, 16)
            ForEach(ToolPage.allCases) { page in
                Button { select(page) } label: {
                    HStack(spacing: 12) {
                        InstrumentIcon(name: page.icon, color: InterfaceStyle.color(for: page), size: 32)
                        Text(page.rawValue).font(.system(size: 15, weight: model.page == page ? .semibold : .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                    }.foregroundColor(.white)
                        .padding(.horizontal, 13).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            if model.page == page {
                                RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.16))
                                    .matchedGeometryEffect(id: "selection", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .modifier(HoverNavigation { select(page) })
                    .padding(.horizontal, 13).accessibilityLabel(page.rawValue)
                    .accessibilityAddTraits(model.page == page ? [.isSelected] : [])
            }
            Spacer(minLength: 15)
            Button { model.showShortcutSettings?(nil) } label: {
                HStack(spacing: 6) {
                    Label("快捷键与操作指南", systemImage: "keyboard").font(.system(size: 11)).fixedSize()
                    ShortcutBadge(keys: shortcuts.hint("app.guide"))
                }.foregroundColor(.white.opacity(0.88)).frame(maxWidth: .infinity).padding(.vertical, 9)
                    .background(Color.white.opacity(0.08)).cornerRadius(9).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, 17)
            Text("macOS 12+").font(.system(size: 10)).foregroundColor(.white.opacity(0.6))
                .padding(.top, 9).padding(.bottom, 18)
        }.frame(width: 218)
            .background {
                if reduceTransparency { InterfaceStyle.graphite }
                else {
                    // A dark native material keeps white navigation legible over any desktop.
                    FrostedMaterial(appearance: .darkAqua)
                    Color.black.opacity(0.08)
                }
            }
            .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.10)).frame(width: 0.5) }
    }
}

struct SectionBlock<Content: View>: View {
    let title: String
    var detail: String = ""
    var minimumHeight: CGFloat = 0
    @ViewBuilder var content: () -> Content
    @Environment(\.workspaceSections) private var card
    var body: some View {
        Group {
            if card {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 10) {
                        InstrumentIcon(name: InterfaceStyle.sectionIcon(title).0, color: InterfaceStyle.sectionIcon(title).1, size: 27)
                        Text(title).font(.system(size: 15, weight: .semibold))
                    }.padding(.leading, 2)
                    VStack(alignment: .leading, spacing: 15) {
                        content()
                        if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary).fixedSize(horizontal: false, vertical: true) }
                    }.padding(18).frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .topLeading).instrumentSurface()
                }
            }
            else { section }
        }
    }
    private var section: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                Text(title).font(.system(size: card ? 15 : 17, weight: .semibold)).fixedSize(horizontal: true, vertical: false); Spacer(minLength: 0)
                if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true) }
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct EmptyState: View {
    let icon: String; let title: String; let detail: String
    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: icon).font(.system(size: 32, weight: .light)).foregroundColor(accent.opacity(0.75))
            Text(title).font(.system(size: 16, weight: .medium))
            Text(detail).font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center).frame(maxWidth: 410)
        }.frame(maxWidth: .infinity).padding(.vertical, 45)
    }
}
struct DisabledView: View {
    let title: String
    var body: some View { EmptyState(icon: "power", title: title, detail: "前往设置重新启用，即可使用此模块。") }
}
struct ActionTile: View {
    let icon: String; let title: String; let detail: String; let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                InstrumentIcon(name: icon, color: title == "找回复制" ? InterfaceStyle.pink : (title == "整理文件" ? InterfaceStyle.amber : InterfaceStyle.cyan), size: 34)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(.primary)
                Text(detail).font(.system(size: 11)).foregroundColor(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 104, alignment: .leading).padding(16)
                .instrumentSurface(tint: hovering ? accent : nil).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}
struct OverviewView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var monitor: MonitorService
    @ObservedObject var clipboard: ClipboardService
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                InstrumentIcon(name: "square.grid.2x2", color: InterfaceStyle.cyan, size: 27)
                Text("常用工具").font(.system(size: 15, weight: .semibold))
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ActionTile(icon: "viewfinder", title: "截取屏幕", detail: model.shortcuts.display("quick.screenshot")) { model.takeScreenshot() }
                ActionTile(icon: "doc.on.clipboard", title: "找回复制", detail: model.shortcuts.display("quick.clipboard")) { model.showClipboard?(false) }
                ActionTile(icon: "folder.badge.plus", title: "整理文件", detail: "模板与右键工具") { model.navigate(.files) }
                ActionTile(icon: "rectangle.split.2x1", title: "安排窗口", detail: "分屏与专注工具") { model.navigate(.utilities) }
            }
            SectionBlock(title: "此刻的 Mac", detail: monitor.enabled ? "每 2 秒更新" : "监控已暂停") {
                HStack(spacing: 25) {
                    MetricView(title: "CPU 使用率", value: monitor.snapshot.cpu.map { String(format: "%.0f%%", $0) } ?? "—", detail: "所有核心平均")
                    Divider().frame(height: 58)
                    MetricView(title: "内存使用", value: MetricFormatting.percent(monitor.snapshot.memoryAvailable ? monitor.snapshot.memoryPercent : nil), detail: monitor.snapshot.memoryAvailable ? bytes(monitor.snapshot.memoryUsed) : "等待可用读数")
                    Divider().frame(height: 58)
                    MetricView(title: "磁盘可用", value: monitor.snapshot.diskTotal == 0 ? "—" : bytes(monitor.snapshot.diskFree), detail: "用户所在卷")
                }.padding(.vertical, 8)
            }
            SectionBlock(title: "按自己的习惯使用") {
                InfoRow(icon: "doc.on.clipboard", title: clipboard.enabled ? "剪贴板历史已开启" : "剪贴板历史默认关闭", detail: clipboard.enabled ? "已保存 \(clipboard.entries.count) 项内容；可随时暂停或清空。" : "开启后记录文本、图片和文件。保密标记的内容会跳过。")
                InfoRow(icon: "lock.shield", title: "权限在需要时申请", detail: "截图需屏幕录制权限，窗口控制与直接粘贴需辅助功能权限。")
            }
        }
    }
}
struct InfoRow: View {
    let icon: String; let title: String; let detail: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 16)).foregroundColor(accent).frame(width: 23).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 3)
    }
}
struct MetricView: View {
    let title: String; let value: String; let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12)).foregroundColor(.secondary)
            Text(value).font(.system(size: 27, weight: .medium)).monospacedDigit()
            Text(detail).font(.system(size: 11)).foregroundColor(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
