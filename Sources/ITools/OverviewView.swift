import AppKit
import SwiftUI
import IToolsCore

struct OverviewView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clipboard: ClipboardService
    @ObservedObject var shortcuts: ShortcutManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.practicingPin && model.captureEnabled {
                PinLesson(capture: model.capture, temporaryKeys: shortcuts.hint("capture.temporaryPin")) {
                    if !ProcessInfo.processInfo.arguments.contains("--smoke-test") {
                        UserDefaults.standard.set(true, forKey: "overview.pinLessonCompleted")
                    }
                    model.practicingPin = false
                }
            }
            HStack {
                Text("常用操作").font(.system(size: 15, weight: .semibold))
                Spacer()
                if !shortcuts.failures.isEmpty {
                    Button("修改冲突快捷键…") { model.showShortcutConflicts?() }
                        .buttonStyle(.plain).foregroundColor(accent)
                }
                if !model.practicingPin && model.captureEnabled {
                    Button { model.practicingPin = true } label: {
                        Label("练习空格贴图", systemImage: "play.circle")
                    }.buttonStyle(.plain).foregroundColor(accent)
                }
            }
            HStack(spacing: 12) {
                action("区域截图", "viewfinder", InterfaceStyle.violet, "quick.screenshot",
                       "空格贴图会保存并复制，点「仅贴图」保留剪贴板。Tab 切换长截图") { model.takeScreenshot() }
                action(clipboard.enabled || !clipboard.entries.isEmpty ? "剪贴板" : "开启剪贴板记录",
                       "doc.on.clipboard", InterfaceStyle.pink, "quick.clipboard",
                       clipboard.enabled ? "查看历史，悬停图片按空格贴出" : "打开面板，确认开启后才记录新的复制内容") {
                    model.showClipboard?(false)
                }
                action("提取文字", "text.viewfinder", InterfaceStyle.cyan, "quick.ocr",
                       "框选屏幕上的文字，在浮窗中编辑或翻译") { model.takeScreenshot(ocr: true) }
                action("区域录屏", "record.circle", InterfaceStyle.amber, "record.region",
                       "选择录制范围，确认后开始录制") { model.performCommand("record.region") }
            }
            PinGroupControls(capture: model.capture, shortcut: shortcuts.badge("capture.togglePins"))
            HStack(spacing: 12) {
                link(.files, title: "整理文件", subtitle: "访达右键与批量操作")
                link(.utilities, title: "安排窗口", subtitle: "分屏、还原与专注")
                link(.clipboard, title: "快捷短语", subtitle: "管理常用回复和分组")
            }
            OverviewStatus(monitor: model.monitor) { model.navigate(.monitor) }
            HStack(spacing: 6) {
                Image(systemName: "menubar.rectangle")
                Text("关闭主窗口后，从菜单栏或快捷面板继续使用")
                ShortcutBadge(keys: shortcuts.badge("app.toolbox"))
                Spacer()
                Button("打开面板") { model.showToolbox?() }.buttonStyle(.plain).foregroundColor(accent)
            }.font(.system(size: 12)).foregroundColor(InterfaceStyle.secondary)
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.practicingPin)
    }

    private func action(_ title: String, _ icon: String, _ color: Color, _ id: String, _ detail: String,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    InstrumentIcon(name: icon, color: color, size: 31)
                    Spacer()
                    ShortcutBadge(keys: shortcuts.badge(id))
                }
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.9)
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading).instrumentSurface(tint: color)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(detail)
    }

    private func open(_ page: ToolPage) {
        if page == .clipboard { clipboard.showingSnippets = true }
        if page == .utilities { model.utilityAnchor = "utility.layout" }
        model.page = page
    }

    private func link(_ page: ToolPage, title: String, subtitle: String) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 11) {
                Image(systemName: page.icon).font(.system(size: 17, weight: .medium))
                    .foregroundColor(InterfaceStyle.color(for: page))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(subtitle).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary)
            }.padding(14).frame(maxWidth: .infinity).instrumentSurface(radius: 13).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(HoverNavigation(delay: 200) { open(page) })
    }
}

private struct OverviewStatus: View {
    @ObservedObject var monitor: MonitorService
    let show: () -> Void
    var body: some View {
        Button(action: show) {
            HStack(spacing: 17) {
                Label("系统状态", systemImage: "waveform.path.ecg").font(.system(size: 13, weight: .medium))
                Spacer()
                if monitor.enabled {
                    Text("CPU  " + MetricFormatting.percent(monitor.snapshot.cpu))
                    Text("内存  " + MetricFormatting.percent(monitor.snapshot.memoryAvailable ? monitor.snapshot.memoryPercent : nil))
                    Text("可用磁盘  " + (monitor.snapshot.diskTotal > 0 ? bytes(monitor.snapshot.diskFree) : "—"))
                } else { Text("监控已暂停") }
                Image(systemName: "chevron.right")
            }.font(.system(size: 12)).monospacedDigit().padding(15).instrumentSurface(radius: 13).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// The exercise uses the real pin, including selection, editing and edge docking.
private struct PinLesson: View {
    @ObservedObject var capture: CaptureService
    let temporaryKeys: String?
    let finish: () -> Void
    @State private var anchor = LessonImageAnchor()
    private var pinned: Bool { capture.lessonPin != nil }
    private var hidden: Bool {
        guard let pin = capture.lessonPin else { return false }
        return capture.hiddenPins.contains(ObjectIdentifier(pin))
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                Label(hidden ? "示例已隐藏" : pinned ? "贴图已置顶" : "贴图练习", systemImage: pinned ? "checkmark.circle.fill" : "pin.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundColor(accent)
                Text(hidden ? "恢复贴图后继续练习" : pinned ? "试着把贴图收在屏幕边" : "按下空格，把图片留在手边")
                    .font(.system(size: 19, weight: .semibold))
                Text(hidden ? "在下方的贴图栏恢复隐藏的贴图。也可以直接结束练习，其他贴图会保持隐藏。" :
                     pinned ? "拖动贴图标题栏到屏幕左边或右边，松手收起。悬停查看，单击恢复。" :
                     "练习无需录屏权限，不存图、不改剪贴板。实际截图时可选以下两种方式。")
                    .font(.system(size: 12)).lineSpacing(3).foregroundColor(InterfaceStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("空格贴图").fontWeight(.semibold)
                        Text("保存并复制").foregroundColor(InterfaceStyle.secondary)
                    }
                    Divider().frame(height: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text("仅贴图").fontWeight(.semibold)
                            ShortcutBadge(keys: temporaryKeys)
                        }
                        Text("不保存，保留剪贴板").foregroundColor(InterfaceStyle.secondary)
                    }
                }.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    if pinned {
                        Button("关闭示例并完成") { capture.lessonPin?.close(); finish() }
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("lesson.finish")
                    } else {
                        Button { capture.pinLesson(from: anchor.frame) } label: {
                            Label("贴出示例    空格", systemImage: "pin")
                        }.keyboardShortcut(.space, modifiers: []).buttonStyle(.borderedProminent)
                            .disabled(capture.busy).accessibilityIdentifier("lesson.pin")
                        Button("跳过", action: finish).buttonStyle(.plain).foregroundColor(InterfaceStyle.secondary)
                    }
                }.padding(.top, 3)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(nsImage: PinLessonImage.sample).resizable().interpolation(.high)
                .frame(width: 282, height: 141).clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                .background(anchor).accessibilityLabel("示例行程单，上海虹桥到杭州东")
        }.padding(22)
            .background(LinearGradient(colors: [accent.opacity(0.03), InterfaceStyle.cyan.opacity(0.15)],
                                       startPoint: .leading, endPoint: .trailing))
            .instrumentSurface(radius: 18, tint: accent)
    }
}

private struct LessonImageAnchor: NSViewRepresentable {
    let marker = NSView()
    var frame: CGRect? { marker.window?.convertToScreen(marker.convert(marker.bounds, to: nil)) }
    func makeNSView(context: Context) -> NSView { marker }
    func updateNSView(_ view: NSView, context: Context) {}
}

enum PinLessonImage {
    static let sample: NSImage = {
        let size = NSSize(width: 376, height: 188)
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }
        let bounds = NSRect(origin: .zero, size: size)
        NSColor.white.setFill(); bounds.fill()
        let blue = NSColor(srgbRed: 0.04, green: 0.27, blue: 0.42, alpha: 1)
        let teal = NSColor(srgbRed: 0.02, green: 0.55, blue: 0.55, alpha: 1)
        NSGradient(starting: blue, ending: teal)?.draw(in: NSRect(x: 0, y: 80, width: 376, height: 108), angle: 0)
        NSColor(srgbRed: 1, green: 0.90, blue: 0.67, alpha: 1).setFill()
        NSBezierPath(ovalIn: CGRect(x: 311, y: 132, width: 30, height: 30)).fill()
        for i in [0, 1] {
            let wave = NSBezierPath()
            wave.move(to: CGPoint(x: 0, y: 80))
            wave.curve(to: CGPoint(x: 376, y: i == 0 ? 133 : 101),
                       controlPoint1: CGPoint(x: 123, y: i == 0 ? 121 : 83),
                       controlPoint2: CGPoint(x: 169, y: 45))
            wave.line(to: CGPoint(x: 376, y: 80)); wave.close()
            NSColor.white.withAlphaComponent(0.17).setFill(); wave.fill()
        }
        func text(_ value: String, x: CGFloat, y: CGFloat, size: CGFloat, color: NSColor) {
            (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes:
                [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: color])
        }
        text("行程单   /   示例", x: 22, y: 149, size: 15, color: .white)
        text("上海虹桥   →   杭州东", x: 21, y: 103, size: 25, color: .white)
        for (x, label, value) in [(22.0,"出发时间","09:30"), (149.0,"车厢","06 车"), (267.0,"座位","12 A")] {
            text(label, x: x, y: 46, size: 14, color: .darkGray)
            text(value, x: x, y: 14, size: 21, color: blue)
        }
        return image
    }()
}
