import SwiftUI
import AppKit
import IToolsCore
import AVFoundation

struct CapturePage: View {
    @ObservedObject var capture: CaptureService
    @ObservedObject var shortcuts: ShortcutManager
    @State private var editorText = CaptureTextOverlay()
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PinGroupControls(capture: capture, shortcut: shortcuts.hint("capture.togglePins"))
            HStack {
                Button { capture.capture() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "viewfinder")
                        Text("截图")
                        ShortcutBadge(keys: shortcuts.hint("quick.screenshot"))
                    }.fixedSize()
                }.buttonStyle(.borderedProminent)
                Button { capture.capture(fullScreen: true) } label: {
                    HStack(spacing: 6) { Text("全屏"); ShortcutBadge(keys: shortcuts.hint("capture.full")) }
                }
                Button("延时 3 秒") { capture.capture(delay: 3) }
                Button { capture.openImage() } label: {
                    HStack(spacing: 6) { Text("打开图片"); ShortcutBadge(keys: shortcuts.hint("capture.open")) }
                }
                Menu("更多") {
                    Button("纵向拼接图片（按文件名排序）") { capture.stitch() }
                    Button("取色并复制 HEX") { capture.pickColor() }
                    Button("打开截图文件夹") {
                        NoticeCenter.shared.perform {
                            try FileManager.default.createDirectory(at: capture.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(capture.folder)
                        }
                    }
                }.frame(width: 85)
                if capture.busy { ProgressView().controlSize(.small) }
            }.disabled(capture.busy)
            HStack(spacing: 16) {
                HStack(spacing: 5) { ShortcutBadge(keys: "空格"); Text("框选前选窗口") }
                    .help("按空格后用方向键切换窗口，回车建立选区，再按回车完成")
                HStack(spacing: 5) { ShortcutBadge(keys: "方向键"); Text("微调选区") }
                    .help("每次移动 1 像素，⌘ 加方向键扩大边界，⇧ 加方向键缩小边界")
                Label("向下滚动截长图", systemImage: "arrow.down")
                    .help("框选至少 80 × 100 点的区域，在选区内用滚轮或触控板向下滚动即可拼接")
                HStack(spacing: 5) { ShortcutBadge(keys: "空格 / ⌘T"); Text("框选后贴图") }
                    .help("贴图上滚轮缩放，按住 ⌘ 滚动调节透明度，双击恢复")
            }.font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
            if capture.document.image != nil { EditorView(capture: capture, document: capture.document, imageText: editorText).padding(16).instrumentSurface() }
            else { EmptyState(icon: "viewfinder", title: "从一张截图开始", detail: "框选后可直接标注，按回车保存并复制，按 Esc 取消。滚动时点「标注」可暂停并编辑长图。") }
            if capture.recognitionOutdated {
                HStack {
                    Label("图片已修改，原识别结果已失效", systemImage: "text.viewfinder")
                    Spacer()
                    Button("重新识别") { capture.recognize() }.disabled(capture.busy)
                }.padding(14).instrumentSurface()
            } else if !capture.recognizedText.isEmpty {
                let revision = capture.editorRevision
                SectionBlock(title: "识别结果", detail: "点按文字行核对原图 · 下划线提示易混字符") {
                    CaptureReviewEditor(text: Binding(get: { capture.recognizedText }, set: { capture.editRecognizedText($0, revision: revision) }),
                                        boxes: capture.recognitionBoxes, highlight: editorText.review)
                        .id(revision).frame(height: 120).border(Color.secondary.opacity(0.2))
                    HStack {
                        Button("复制文字") {
                            guard revision == capture.editorRevision, !capture.recognizedText.isEmpty else { return }
                            copyText(capture.recognizedText)
                        }
                        Button("翻译") { capture.showRecognitionResult(translate: true) }
                    }
                }
            }
            if !capture.recognitionOutdated && !capture.recognizedCodes.isEmpty {
                let revision = capture.editorRevision
                CaptureCodeResults(text: capture.recognizedText, codes: capture.recognizedCodes) { value, label in
                    guard revision == capture.editorRevision else { return }
                    if copyText(value) { NoticeCenter.shared.success("已复制" + label) }
                    else { NoticeCenter.shared.report(UserFacingError("复制失败，请重试")) }
                }.id(revision).padding(14).instrumentSurface()
            }
            if let draft = capture.previousTextDraft {
                DisclosureGroup("查看修改前的手动草稿（可能包含已遮盖内容）") {
                    Text(draft).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    Button("丢弃旧草稿") { capture.previousTextDraft = nil }
                }.padding(14).instrumentSurface()
            }
            if !capture.pickedColor.isEmpty { Text("最近取色：" + capture.pickedColor).font(.system(size: 12)).textSelection(.enabled) }
            if !capture.recent.isEmpty {
                SectionBlock(title: "最近截图", detail: "悬停预览 · 空格贴图 · 单击编辑") {
                    GlassScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(Array(capture.recent.prefix(12)), id: \.self) { url in
                                Button { capture.openImage(url) } label: {
                                    VStack {
                                        HistoryThumbnail(source: .capture(url), width: 116, height: 72)
                                        Text(url.lastPathComponent).font(.system(size: 9)).lineLimit(1).frame(width: 116)
                                    }
                                }.buttonStyle(.plain)
                                    .background(HistoryPreviewTarget(source: .capture(url)) { frame in
                                        guard !capture.busy, capture.recent.contains(url) else { return }
                                        _ = capture.pinRecentImage(url, from: frame)
                                    })
                            }
                        }
                    }
                }
            }
        }
    }
}

enum CaptureRecognitionPanel {
    static func setResult(_ result: CaptureTextResult, in panel: FloatingToolPanel, owner: NSWindow? = nil) {
        let previousFrame = panel.styleMask.contains(.resizable) ? panel.frame : nil
        panel.styleMask.insert(.resizable)
        panel.isMovableByWindowBackground = false
        panel.contentView = NSHostingView(rootView: result)
        if let previousFrame {
            panel.setFrame(previousFrame, display: true)
        } else {
            place(panel, size: NSSize(width: 460, height: result.codes.isEmpty ? 340 : 440), owner: owner)
        }
    }

    static func place(_ panel: FloatingToolPanel, size: CGSize, owner: NSWindow?) {
        guard let pin = owner as? PinnedImagePanel, let visible = pin.screen?.visibleFrame else {
            panel.place(size: size)
            return
        }
        let others = NSApp.windows.compactMap { window -> CGRect? in
            guard let other = window as? PinnedImagePanel, other !== pin, other.isVisible,
                  !other.isMiniaturized, other.occupiedFrame.intersects(visible) else { return nil }
            return other.occupiedFrame
        }
        panel.setFrame(resultFrame(beside: pin.occupiedFrame, size: size, visible: visible, avoiding: others), display: true)
    }

    static func resultFrame(beside pin: CGRect, size: CGSize, visible: CGRect, avoiding others: [CGRect] = []) -> CGRect {
        let gap: CGFloat = 12
        let width = min(size.width, visible.width), height = min(size.height, visible.height)
        func sideWidth(_ room: CGFloat) -> CGFloat {
            min(width, max(CaptureTextResult.minimumWidth, room - gap))
        }
        func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> CGRect {
            CGRect(x: min(max(x, visible.minX), visible.maxX - w),
                   y: min(max(y, visible.minY), visible.maxY - height), width: w, height: height)
        }
        let right = sideWidth(visible.maxX - pin.maxX), left = sideWidth(pin.minX - visible.minX)
        let candidates = [
            frame(pin.maxX + gap, pin.maxY - height, right),
            frame(pin.minX - gap - left, pin.maxY - height, left),
            frame(pin.minX, pin.minY - gap - height, width),
            frame(pin.minX, pin.maxY + gap, width)
        ]
        func overlap(_ rect: CGRect, _ obstacle: CGRect) -> CGFloat {
            let intersection = obstacle.intersection(rect)
            return intersection.width * intersection.height
        }
        // Try the right side first. Slide along each side to use gaps between neighbouring pins.
        var best = candidates[0]
        var score = (CGFloat.infinity, CGFloat.infinity)
        for (index, base) in candidates.enumerated() {
            var positions = [base]
            if !others.isEmpty {
                let horizontal = index >= 2
                let edges = horizontal ? [visible.minX, visible.maxX - base.width] : [visible.minY, visible.maxY - height]
                let stops = others.flatMap { other in
                    horizontal ? [other.minX - base.width - gap, other.maxX + gap] : [other.minY - height - gap, other.maxY + gap]
                }
                let farX = index == 0 ? visible.maxX - base.width : visible.minX
                let farY = index == 2 ? visible.minY : visible.maxY - height
                for stop in [horizontal ? base.minX : base.minY] + edges + stops {
                    positions.append(horizontal ? frame(stop, base.minY, base.width) : frame(base.minX, stop, base.width))
                    positions.append(horizontal ? frame(stop, farY, base.width) : frame(farX, stop, base.width))
                }
            }
            for rect in positions {
                let value = (overlap(rect, pin), others.reduce(CGFloat.zero) { $0 + overlap(rect, $1) })
                if value == (0, 0) { return rect }
                if value < score { best = rect; score = value }
            }
        }
        return best
    }

    static func makePanel(text: String, translate: Bool = false, boxes: [CGRect] = [], source: CGImage? = nil,
                          codes: [String] = [], pasteboard: NSPasteboard = .general,
                          applyCorrection: ((String, String) -> Bool)? = nil) -> FloatingToolPanel {
        let panel = FloatingToolPanel(title: "屏幕识别结果")
        let close = { [weak panel] in
            panel?.close()
            panel?.contentView = nil
        }
        if text.isEmpty && codes.isEmpty {
            panel.contentView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 12) {
                Label("屏幕识别结果", systemImage: "text.viewfinder").font(.headline)
                Text("未识别到文字或二维码，试试更清晰的图片。").foregroundColor(.secondary)
                Button("关闭") { close() }.keyboardShortcut(.cancelAction)
            }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                .capturePanel())
            panel.place(size: NSSize(width: 460, height: 130))
        } else {
            setResult(CaptureTextResult(text: text, translate: translate, pasteboard: pasteboard, closeAfterCopy: true,
                                        boxes: boxes, source: source, codes: codes, applyCorrection: applyCorrection) { close() }, in: panel)
        }
        return panel
    }
}

struct EditorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var capture: CaptureService
    @ObservedObject var document: AnnotationDocument
    @State private var zoom = 1.0
    @State var imageText = CaptureTextOverlay()
    @ViewBuilder private var historyControls: some View {
        if document.editingTextID == nil {
            Button("撤销") { document.undo() }.disabled(!document.canUndo).keyboardShortcut("z", modifiers: .command)
            Button("重做") { document.redo() }.disabled(!document.canRedo).keyboardShortcut("z", modifiers: [.command, .shift])
        } else {
            Button("撤销") { document.undo() }.disabled(!document.canUndo)
            Button("重做") { document.redo() }.disabled(!document.canRedo)
        }
    }
    private var tools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MarkTool.allCases) { tool in
                        Button { document.tool = tool; if tool != .select { document.select(nil) } } label: {
                            Group {
                                if tool == .text { Text("T").font(.system(size: 17, weight: .semibold, design: .serif)) }
                                else { Image(systemName: tool.icon) }
                            }.frame(width: 25, height: 23)
                                .foregroundColor(document.interactionTool == tool ? accent :
                                    colorScheme == .dark ? .primary : CaptureStyle.tool)
                                .overlay(RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(document.interactionTool == tool ? accent : .clear, lineWidth: 1))
                        }.help(tool.rawValue).accessibilityLabel(tool.rawValue)
                            .modifier(HoverNavigation(delay: 125) { document.hoverTool(tool) })
                            .accessibilityAddTraits(document.interactionTool == tool ? .isSelected : [])
                    }
                }
            }
            .frame(height: 36)
    }
    private var styleControls: some View {
        HStack(spacing: 12) {
                ColorPicker("颜色", selection: $document.color).labelsHidden().frame(width: 36)
                    .onChange(of: document.color) { _ in document.applyStyle() }
                Slider(value: $document.lineWidth, in: 2...30, onEditingChanged: { editing in if !editing { document.applyStyle() } })
                    .frame(width: 95).help(document.selected?.tool == .text ? "文字大小" : "线条粗细")
                Text(document.selected?.tool.rawValue ?? "新标注").font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
                Button("删除") { document.deleteSelected() }.disabled(document.selected == nil)
                historyControls
            }.controlSize(.small)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            tools
            styleControls
            Text("用选择工具拖选图片中的文字即可复制或翻译。拖动标注可移动，双击文字标注可编辑。")
                .font(.system(size: 11)).foregroundColor(.secondary)
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    AnnotationCanvas(document: document, imageText: imageText, pin: capture.pin)
                        .frame(width: geometry.size.width * zoom,
                               height: max(335, (geometry.size.width - 28) * (document.image?.size.height ?? 1) / max(1, document.image?.size.width ?? 1)) * zoom)
                }
            }.frame(height: 335).cornerRadius(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.18)))
            HStack {
                Text(document.editingTextID != nil ? "正在编辑文字 · 点击其他位置保存 · Esc 取消" : document.interactionTool.rawValue + "工具").font(.system(size: 11)).foregroundColor(.secondary)
                Slider(value: $zoom, in: 1...3).frame(width: 75).help("放大图片以精确标注")
                Text("\(Int(zoom * 100))%").font(.system(size: 10)).monospacedDigit()
                Button("适合宽度") { zoom = 1 }.controlSize(.small)
                Spacer()
            }
            HStack {
                Spacer()
                CaptureTextButtons(overlay: imageText, editor: capture).labelStyle(.titleOnly)
                Button("文字与二维码") { capture.recognize() }.disabled(capture.busy)
                Button("贴图") { capture.pin() }.help("图片画布获得焦点时，按空格贴图")
                CaptureCopyButton { capture.copyImage() }.disabled(capture.busy)
                Button("导出…") { capture.exportImage() }
            }
        }
    }
}
struct PinGroupControls: View {
    @ObservedObject var capture: CaptureService
    let shortcut: String?

    var body: some View {
        if !capture.pins.isEmpty {
            HStack(spacing: 8) {
                Button { capture.showPinList() } label: {
                    HStack(spacing: 4) {
                        Label("\(capture.pins.count) 张贴图", systemImage: "pin.fill")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundColor(accent).font(.system(size: 12, weight: .medium))
                    .frame(minHeight: 24).contentShape(Rectangle())
                }.buttonStyle(.plain).help("打开贴图清单，查找单张贴图或添加临时备注").accessibilityIdentifier("pins.list")
                Spacer()
                if !capture.hiddenPins.isEmpty && capture.hiddenPins.count < capture.pins.count {
                    Button("恢复隐藏的 \(capture.hiddenPins.count) 张") { capture.restoreHiddenPins() }
                }
                Button { capture.togglePins() } label: {
                    HStack(spacing: 5) {
                        Text(capture.pinGroupAction)
                        ShortcutBadge(keys: shortcut)
                    }
                }.accessibilityIdentifier("pins.toggle")
            }.disabled(capture.busy).padding(.vertical, 6).padding(.horizontal, 12)
                .instrumentSurface(radius: 11, tint: accent)
        }
    }
}
