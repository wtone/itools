import SwiftUI
import AppKit

enum CaptureStyle {
    static let toolbarSize = CGSize(width: 660, height: 94)
    static let ink = Color(white: 0.16)
    static let muted = Color(white: 0.40)
    static let tool = Color(red: 0.31, green: 0.37, blue: 0.44)
    static let action = Color(InterfaceStyle.actionBlue)
    static let selection = InterfaceStyle.selectionBlue
    static let line = Color.black.opacity(0.09)
}

extension View {
    func capturePanel(radius: CGFloat = 12) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .foregroundColor(CaptureStyle.ink)
            .tint(CaptureStyle.action)
            .background(shape.fill(Color.white).shadow(color: .black.opacity(0.16), radius: 6, y: 2))
            .overlay(shape.strokeBorder(CaptureStyle.line, lineWidth: 0.75).allowsHitTesting(false))
            .environment(\.colorScheme, .light)
    }
}

struct CaptureButtonStyle: ButtonStyle {
    var selected = false
    var prominent = false
    var showsHover = true

    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration, selected: selected, prominent: prominent, showsHover: showsHover)
    }

    private struct Content: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let prominent: Bool
        let showsHover: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var hovering = false

        var body: some View {
            let strong = contrast == .increased
            let tint = prominent ? Color.white : strong ? .black : selected ? CaptureStyle.action : CaptureStyle.tool
            let fill = prominent ? CaptureStyle.action : selected ? CaptureStyle.action.opacity(0.10) : Color.clear
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            configuration.label
                .font(.system(size: 12, weight: prominent || selected ? .semibold : .medium))
                .foregroundColor(tint)
                .padding(.horizontal, prominent ? 12 : 6)
                .frame(minWidth: 30, minHeight: 30)
                .background(fill.overlay(Color.black
                    .opacity(configuration.isPressed ? 0.09 : hovering && enabled ? 0.045 : 0)))
                .clipShape(shape)
                .overlay(shape.strokeBorder(selected || (strong && prominent) ? tint : .clear,
                                            lineWidth: strong ? 2 : 1).allowsHitTesting(false))
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : strong ? 0.55 : 0.36)
                .onHover { if showsHover { hovering = $0 } }
        }
    }
}

struct CaptureCopyButton: View {
    var hint = "完成并复制"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 42, height: 30)
                .background(Color(red: 0.02, green: 0.76, blue: 0.41), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("完成并复制")
        .help(hint)
    }
}

struct CapturePinLabel: View {
    var title = "贴图"
    var shortcut: String? = "空格"

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                Label(title, systemImage: "pin")
                ShortcutBadge(keys: shortcut)
            }
            Text("保存并复制").font(.system(size: 10)).foregroundColor(CaptureStyle.muted)
        }.fixedSize()
    }
}

struct TemporaryPinButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text("仅贴图")
                Text("保留剪贴板").font(.system(size: 10)).foregroundColor(CaptureStyle.muted)
            }.fixedSize()
        }
            .help("临时置顶，不保存、不替换剪贴板")
    }
}

struct CaptureAnnotationTools<Heading: View, Action: View>: View {
    @ObservedObject var document: AnnotationDocument
    let pixelScale: CGFloat
    let overlay: CaptureTextOverlay?
    let hint: String
    var warning = ""
    let completeTitle: String?
    var returnsToSelection = false
    let complete: () -> Void
    let cancel: () -> Void
    @ViewBuilder var heading: () -> Heading
    @ViewBuilder var action: () -> Action

    private let tools: [MarkTool] = [.select, .rectangle, .ellipse, .arrow, .line, .pen, .text, .fill, .redact]
    private var styleTool: MarkTool { document.selected?.tool ?? document.tool }
    private var divider: some View {
        Rectangle().fill(CaptureStyle.line).frame(width: 1, height: 18).padding(.horizontal, 5)
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < CaptureStyle.toolbarSize.width
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    heading()
                    Spacer(minLength: 0)
                    if !warning.isEmpty {
                        Text(warning).foregroundColor(.red)
                    } else if styleTool == .select || styleTool == .redact {
                        Text(styleTool == .redact ? "拖动遮盖敏感内容" : hint)
                            .foregroundColor(CaptureStyle.muted)
                    } else {
                        palette
                    }
                    Spacer(minLength: 0)
                    if let overlay {
                        CaptureTextButtons(overlay: overlay)
                    }
                }
                .font(.system(size: 11)).frame(maxWidth: .infinity, minHeight: 44)
                Rectangle().fill(CaptureStyle.line).frame(height: 1)
                HStack(spacing: 0) {
                    ForEach(tools) { tool in
                        Button {
                            document.tool = tool
                            document.select(nil)
                        } label: {
                            Group {
                                if tool == .text { Text("T").font(.system(size: 17, weight: .semibold, design: .serif)) }
                                else { Image(systemName: tool == .pen ? "pencil" : tool.icon).font(.system(size: 15, weight: .medium)) }
                            }.frame(width: 18, height: 18)
                        }
                        .buttonStyle(CaptureButtonStyle(selected: document.interactionTool == tool, showsHover: false))
                        .modifier(HoverNavigation(delay: 125) { document.hoverTool(tool) })
                        .help(tool == .select ? "移动标注，拖选图片文字可复制或翻译" : tool.rawValue)
                        .accessibilityLabel(tool.rawValue)
                        .accessibilityAddTraits(document.interactionTool == tool ? .isSelected : [])
                    }
                    divider
                    Button { document.undo() } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 15)) }
                        .disabled(!document.canUndo).help("撤销 ⌘Z").accessibilityLabel("撤销")
                    Button { document.redo() } label: { Image(systemName: "arrow.uturn.forward").font(.system(size: 15)) }
                        .disabled(!document.canRedo).help("重做 ⇧⌘Z").accessibilityLabel("重做")
                    Spacer(minLength: 0)
                    action()
                    divider
                    Button(action: cancel) {
                        Image(systemName: returnsToSelection ? "arrow.uturn.backward" : "xmark")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .help(returnsToSelection ? "返回原选区，放弃滚动追加的内容和这期间的标注" : "取消 Esc")
                    .accessibilityLabel(returnsToSelection ? "返回选区" : "取消")
                    if let completeTitle {
                        Button(action: complete) { Label(completeTitle, systemImage: "checkmark") }
                            .buttonStyle(CaptureButtonStyle(prominent: true))
                            .help(completeTitle + " ↩")
                    } else {
                        CaptureCopyButton(hint: "完成并复制（回车）", action: complete)
                    }
                }.frame(maxHeight: .infinity)
            }
            .padding(.horizontal, 10)
            .buttonStyle(CaptureButtonStyle())
            .lineLimit(1)
            .labelStyle(CaptureLabelStyle(iconsOnly: compact))
        }
        .capturePanel()
    }

    private var palette: some View {
        HStack(spacing: 2) {
            ForEach(Array([NSColor.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black].enumerated()), id: \.offset) { index, color in
                let current = NSColor(document.color)
                let selected = current == color || (index == 0 && current == NSColor(Color.red))
                let title = ["红色", "黄色", "绿色", "蓝色", "白色", "黑色"][index]
                Button {
                    document.color = Color(color)
                    document.applyStyle()
                } label: {
                    Circle().fill(Color(color)).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.black.opacity(0.17), lineWidth: 0.8))
                        .frame(width: 19, height: 19)
                        .overlay(Circle().stroke(selected ? CaptureStyle.tool : .clear, lineWidth: 1.5))
                        .frame(width: 21, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(title).accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .modifier(HoverNavigation(delay: 145) {
                    guard document.selectedID == nil, document.editingTextID == nil, !selected else { return }
                    document.color = Color(color)
                })
            }
            if styleTool != .fill {
                let sizeTitle = styleTool == .text ? "字号" : "粗细"
                Text(sizeTitle).foregroundColor(CaptureStyle.muted).padding(.leading, 6)
                Slider(value: Binding(get: { document.lineWidth / pixelScale }, set: { document.lineWidth = $0 * pixelScale }),
                       in: 1...12, onEditingChanged: { editing in if !editing { document.applyStyle() } })
                    .controlSize(.small).frame(width: 68).accessibilityLabel(sizeTitle)
            }
        }.fixedSize()
    }
}

struct CaptureLabelStyle: LabelStyle {
    var iconsOnly = false
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 14, weight: .medium))
            if !iconsOnly { configuration.title }
        }.fixedSize()
    }
}
