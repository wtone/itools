import AppKit
import SwiftUI

/// Both live captures and pinned images keep marks in the original image's pixel coordinates.
final class ScrollingAnnotationWorkspace: NSView {
    enum Mode {
        case capture(frames: Int, disposition: CaptureDisposition, limitReached: Bool = false, resume: () -> Void, pin: (CaptureDisposition) -> Void)
        case pinned(completeAndCopy: () -> Void)
        case result(pin: () -> Void)
        case recovery(copy: () -> Void)
    }
    let canvas: CanvasView
    let scrollView = NSScrollView()

    init(frame: CGRect, document: AnnotationDocument, pixelScale: CGFloat, mode: Mode,
         complete: @escaping () -> Void, cancel: @escaping () -> Void) {
        canvas = CanvasView(document: document)
        super.init(frame: frame)
        guard let size = document.image?.size else { return }
        switch mode {
        case .capture(_, _, _, _, let pin):
            canvas.onSpacePin = { pin(.pin) }
            setAccessibilityLabel("长截图标注"); canvas.setAccessibilityLabel("已拼接长图")
        case .pinned: setAccessibilityLabel("编辑贴图"); canvas.setAccessibilityLabel("贴图画布")
        case .result(let pin):
            canvas.onSpacePin = pin
            setAccessibilityLabel("补标注"); canvas.setAccessibilityLabel("截图副本画布")
        case .recovery:
            setAccessibilityLabel("截图未保存"); canvas.setAccessibilityLabel("待另存截图画布")
        }
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.60).cgColor

        let toolbarSize = CGSize(width: min(CaptureStyle.toolbarSize.width, bounds.width - 24), height: CaptureStyle.toolbarSize.height)
        let maxHeight = bounds.height - toolbarSize.height - 56
        let width = min(bounds.width - 48, size.width / pixelScale)
        let height = min(maxHeight, ceil(width * size.height / size.width))
        let bottom = floor((bounds.height - height - toolbarSize.height - 12) / 2)
        let toolbar = NSHostingView(rootView: ScrollingAnnotationToolbar(document: document, overlay: canvas.imageText, pixelScale: pixelScale,
                                                                       mode: mode, complete: complete, cancel: cancel))
        toolbar.frame = CGRect(x: floor(bounds.midX - toolbarSize.width / 2), y: bottom, width: toolbarSize.width, height: toolbarSize.height)
        addSubview(toolbar)

        scrollView.frame = CGRect(x: floor(bounds.midX - width / 2), y: toolbar.frame.maxY + 12, width: width, height: height)
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.documentView = canvas
        addSubview(scrollView)
        canvas.frame = CGRect(origin: .zero, size: CGSize(width: width, height: ceil(width * size.height / size.width)))
        scrollView.tile()
        let contentWidth = scrollView.contentSize.width
        canvas.frame.size = CGSize(width: contentWidth, height: contentWidth * size.height / size.width)
        canvas.imageRectOverride = canvas.bounds
        // A capture starts at the most recent rows. An existing pin opens at the top.
        let startY: CGFloat
        switch mode {
        case .capture: startY = 0
        case .pinned, .result, .recovery: startY = max(0, canvas.bounds.height - scrollView.contentSize.height)
        }
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: startY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

private struct ScrollingAnnotationToolbar: View {
    @ObservedObject var document: AnnotationDocument
    let overlay: CaptureTextOverlay
    let pixelScale: CGFloat
    let mode: ScrollingAnnotationWorkspace.Mode
    let complete: () -> Void
    let cancel: () -> Void

    var body: some View {
        CaptureAnnotationTools(document: document, pixelScale: pixelScale, overlay: overlay,
                               hint: hint, completeTitle: completeTitle, returnsToSelection: isCapture,
                               complete: complete, cancel: cancel) {
            switch mode {
            case .capture(_, _, let limitReached, let resume, _):
                Text("长图标注").font(.system(size: 12, weight: .semibold))
                Button(action: resume) {
                    Label(limitReached ? "返回工具栏" : "继续捕获", systemImage: limitReached ? "arrow.uturn.backward" : "play.fill")
                }.buttonStyle(CaptureButtonStyle(selected: true))
                    .help(limitReached ? "保留标注，返回长截图工具栏" : "保留标注，继续滚动捕获")
            case .pinned:
                Label("编辑贴图", systemImage: "pin").font(.system(size: 12, weight: .semibold))
            case .recovery:
                Label("未保存", systemImage: "exclamationmark.triangle").foregroundColor(.red)
            case .result:
                Label("补标注", systemImage: "pencil.tip").font(.system(size: 12, weight: .semibold))
            }
        } action: {
            switch mode {
            case .capture(_, let disposition, _, _, let pin):
                if disposition != .temporaryPin {
                    TemporaryPinButton { pin(.temporaryPin) }
                }
                if disposition == .saveAndCopy {
                    Button { pin(.pin) } label: { CapturePinLabel() }.help("保存、复制并贴到屏幕（空格或 ⌘T）")
                }
            case .result(let pin):
                Button(action: pin) { CapturePinLabel() }.help("保存、复制并贴到屏幕（空格或 ⌘T）")
            case .recovery(let copy):
                Button(action: copy) { Label("复制", systemImage: "doc.on.doc") }.help("复制截图并保留当前窗口")
            case .pinned(let completeAndCopy):
                CaptureCopyButton(hint: "更新贴图并复制到剪贴板", action: completeAndCopy)
            }
        }
    }

    private var isCapture: Bool {
        if case .capture = mode { return true }
        return false
    }

    private var hint: String {
        switch mode {
        case .capture(let frames, let disposition, let limitReached, _, _):
            if limitReached { return "已到上限 · \(frames) 段 · Esc 返回工具栏" }
            return disposition == .temporaryPin ? "已暂停 · \(frames) 段 · 不保存、不复制" :
                "\(frames) 段 · \(Int(document.image?.size.height ?? 0)) px · 回车完成 · Esc 继续"
        case .recovery: return "回车另存 · Esc 放弃截图"
        case .pinned: return "仅更新当前贴图 · Esc 放弃修改"
        case .result: return "保存副本 · 空格贴图 · Esc 取消"
        }
    }
    private var completeTitle: String? {
        if case .pinned = mode { return "完成" }
        if case .recovery = mode { return "另存为…" }
        if case .capture(_, .temporaryPin, _, _, _) = mode { return "仅贴图 空格" }
        if case .capture(_, .pin, _, _, _) = mode { return "完成并贴图 空格" }
        return nil
    }
}
