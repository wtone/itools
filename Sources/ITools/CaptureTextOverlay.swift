import AppKit
import SwiftUI

struct CaptureTextButtons: View {
    @ObservedObject var overlay: CaptureTextOverlay
    var editor: CaptureService? = nil

    func show(translate: Bool) {
        guard let editor, !translate || overlay.selectedText.isEmpty else {
            overlay.showText(translate: translate)
            return
        }
        overlay.prepare()
        overlay.hideActions()
        if editor.recognitionOutdated || (editor.recognizedText.isEmpty && editor.recognizedCodes.isEmpty) {
            editor.recognize(presentResult: true, pasteboard: overlay.pasteboard, translate: translate)
        } else {
            editor.showRecognitionResult(translate: translate, pasteboard: overlay.pasteboard)
        }
    }

    var body: some View {
        Button { show(translate: false) } label: {
            Label(overlay.recognizing ? "识别中…" : "提取文字", systemImage: "text.viewfinder")
        }.help("提取整张图片的文字，也可以用选择工具直接拖选文字")
        Button { show(translate: true) } label: {
            Label("翻译", systemImage: "character.bubble")
        }.help("翻译选中文字，未选择时翻译全部文字")
    }
}

/// A transparent selection layer. Only the underlying rendered pixels go to Vision or the clipboard.
final class CaptureTextOverlay: NSView, ObservableObject {
    @Published private(set) var recognizing = false
    var statusChanged: () -> Void = {}
    var imageFrame: () -> CGRect = { .zero }
    var renderImage: () -> NSImage? = { nil }
    var canRecognize: () -> Bool = { true }
    var prepare: () -> Void = {}
    var pasteboard: NSPasteboard = .general
    private(set) var lines: [CaptureTextLine] = []
    private(set) var selectedText = ""
    private var ready = false
    private var pendingTranslation: Bool?
    private var debounce: DispatchWorkItem?
    private var operation: BlockOperation?
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private typealias Caret = (line: Int, column: Int)
    private var anchor: Caret?
    private var highlights: [CGRect] = []
    private(set) var reviewBox: CGRect?
    private var actions: NSPanel?
    private var result: FloatingToolPanel?
    var hasSelection: Bool { anchor != nil || !selectedText.isEmpty }
    var isInteracting: Bool { hasSelection || result != nil || pendingTranslation != nil }

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(stop), name: NSWindow.willCloseNotification, object: window)
        }
        invalidate()
    }

    @objc private func stop() {
        debounce?.cancel()
        operation?.cancel()
        operation = nil
        if recognizing { recognizing = false; statusChanged() }
        dismiss()
    }

    func invalidate() {
        stop()
        ready = false
        lines = []
        guard window != nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.recognize() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
    }

    private func recognize() {
        guard window != nil, !isHiddenOrHasHiddenAncestor, canRecognize(), !ready, operation == nil else { return }
        guard let image = renderImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            finish(nil)
            return
        }
        recognizing = true
        statusChanged()
        let work = BlockOperation()
        work.addExecutionBlock { [weak self, weak work] in
            guard work?.isCancelled == false else { return }
            let recognized = try? CaptureTextRecognition.recognize(image, includeCodes: false) { work?.isCancelled != false }
            DispatchQueue.main.async { [weak self, weak work] in
                guard let self, let work, self.operation === work else { return }
                self.operation = nil
                self.finish(recognized)
            }
        }
        operation = work
        Self.queue.addOperation(work)
    }

    private func finish(_ recognized: CaptureTextRecognition?) {
        recognizing = false
        statusChanged()
        lines = recognized?.lines ?? []
        ready = recognized != nil
        if let superview { window?.invalidateCursorRects(for: superview) }
        guard let translate = pendingTranslation else { return }
        pendingTranslation = nil
        if let recognized { present(recognized.text, translate: translate) }
        else { showStatus("识别失败，请重新提取文字。") }
    }

    func showText(translate: Bool) {
        prepare()
        hideActions()
        if translate && !selectedText.isEmpty {
            present(selectedText, translate: true)
        } else if ready {
            present(lines.map(\.text).joined(separator: "\n"), translate: translate)
        } else {
            pendingTranslation = translate
            showStatus("正在本机识别文字…")
            recognize()
        }
    }

    private func present(_ text: String, translate: Bool) {
        guard !text.isEmpty else {
            showStatus("未识别到文字，请尝试更清晰的图片。")
            return
        }
        let boxes = translate && !selectedText.isEmpty ? highlights : lines.map(\.rect)
        let view = CaptureTextResult(text: text, translate: translate, pasteboard: pasteboard,
                                     boxes: boxes, highlight: { [weak self] in self?.review($0) }) { [weak self] in
            self?.closeResult()
        }
        showResult { CaptureRecognitionPanel.setResult(view, in: $0, owner: window) }
    }

    private func showStatus(_ message: String) {
        let view = HStack {
            Text(message)
            Spacer()
            Button("关闭") { [weak self] in self?.closeResult() }.keyboardShortcut(.cancelAction)
        }.buttonStyle(CaptureButtonStyle()).padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity).capturePanel()
        showResult { panel in
            panel.contentView = NSHostingView(rootView: view)
            CaptureRecognitionPanel.place(panel, size: NSSize(width: 340, height: 56), owner: window)
        }
    }

    private func showResult(_ configure: (FloatingToolPanel) -> Void) {
        guard let window else { return }
        let panel = result ?? FloatingToolPanel(title: "图片文字")
        configure(panel)
        if result == nil {
            result = panel
            panel.level = max(.floating, window.level)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    private func closeResult() {
        review(nil)
        pendingTranslation = nil
        guard let panel = result else { return }
        result = nil
        panel.parent?.removeChildWindow(panel)
        panel.close()
        if window?.isVisible == true && window?.canBecomeKey == true { window?.makeKey() }
    }

    func rect(_ box: CGRect) -> CGRect {
        let frame = imageFrame()
        return CGRect(x: frame.minX + box.minX * frame.width, y: frame.minY + box.minY * frame.height,
                      width: box.width * frame.width, height: box.height * frame.height)
    }

    private func caret(at event: NSEvent, nearest: Bool) -> Caret? {
        let point = convert(event.locationInWindow, from: nil)
        var best: (index: Int, distance: CGFloat)?
        for (index, line) in lines.enumerated() {
            let box = rect(line.rect)
            let dx = max(0, box.minX - point.x, point.x - box.maxX)
            let dy = max(0, box.minY - point.y, point.y - box.maxY)
            if !nearest && (dx > 3 || dy > 2) { continue }
            let distance = dx + dy * 3
            if distance < (best?.distance ?? .infinity) { best = (index, distance) }
            if distance == 0 { break }
        }
        guard let index = best?.index else { return nil }
        let line = lines[index], box = rect(line.rect)
        let x = (point.x - box.minX) / max(1, box.width)
        let column = line.edges.indices.min { abs(line.edges[$0] - x) < abs(line.edges[$1] - x) } ?? 0
        return (index, column)
    }

    func hitsText(_ event: NSEvent) -> Bool {
        !event.modifierFlags.contains(.option) && caret(at: event, nearest: false) != nil
    }

    func begin(_ event: NSEvent) -> Bool {
        dismiss()
        guard !event.modifierFlags.contains(.option), let start = caret(at: event, nearest: false) else { return false }
        anchor = start
        window?.makeKey()
        window?.makeFirstResponder(self)
        return true
    }

    func drag(_ event: NSEvent, finished: Bool = false) -> Bool {
        guard let anchor, let end = caret(at: event, nearest: true) else { return false }
        let (first, last) = anchor < end ? (anchor, end) : (end, anchor)
        var parts: [String] = []
        highlights = []
        for index in first.line...last.line {
            let line = lines[index]
            let lower = index == first.line ? first.column : 0
            let upper = index == last.line ? last.column : line.edges.count - 1
            guard upper > lower else { continue }
            parts.append(String(line.text.dropFirst(lower).prefix(upper - lower)))
            let box = line.rect
            highlights.append(CGRect(x: box.minX + box.width * line.edges[lower], y: box.minY,
                                     width: box.width * (line.edges[upper] - line.edges[lower]), height: box.height))
        }
        selectedText = parts.joined(separator: "\n")
        needsDisplay = true
        if finished {
            self.anchor = nil
            if selectedText.isEmpty { dismiss() }
            else { showActions(at: event.locationInWindow) }
        }
        return true
    }

    func review(_ box: CGRect?) {
        guard reviewBox != box else { return }
        reviewBox = box
        if let box { scrollToVisible(rect(box).insetBy(dx: -5, dy: -5)) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let reviewBox {
            let outline = NSBezierPath(roundedRect: rect(reviewBox).insetBy(dx: -2, dy: -2), xRadius: 3, yRadius: 3)
            NSColor.systemOrange.withAlphaComponent(0.15).setFill()
            outline.fill()
            NSColor.systemOrange.setStroke()
            outline.lineWidth = 2
            outline.stroke()
        }
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.36).setFill()
        for box in highlights { rect(box).fill() }
    }

    private func showActions(at point: CGPoint) {
        guard let window, window.isVisible else { return }
        let panel = FloatingToolPanel(title: "所选文字")
        panel.contentView = NSHostingView(rootView: HStack(spacing: 4) {
            Button { [weak self] in self?.copySelection() } label: { Label("复制", systemImage: "doc.on.doc") }
            Rectangle().fill(CaptureStyle.line).frame(width: 1, height: 16)
            Button { [weak self] in self?.showText(translate: true) } label: { Label("翻译", systemImage: "character.bubble") }
        }.buttonStyle(CaptureButtonStyle()).labelStyle(CaptureLabelStyle())
            .frame(maxWidth: .infinity, maxHeight: .infinity).capturePanel(radius: 9))
        let screenPoint = window.convertPoint(toScreen: point)
        let below = screenPoint.y - 62 > (window.screen?.visibleFrame.minY ?? 0)
        panel.place(size: NSSize(width: 138, height: 40), anchor: CGPoint(x: screenPoint.x, y: screenPoint.y + (below ? -40 : 40)))
        panel.level = max(.floating, window.level)
        window.addChildWindow(panel, ordered: .above)
        actions = panel
    }

    func hideActions() {
        guard let panel = actions else { return }
        panel.parent?.removeChildWindow(panel)
        panel.close()
        actions = nil
    }

    @objc func copy(_ sender: Any?) { copySelection() }

    func copySelection() {
        guard !selectedText.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(selectedText, forType: .string)
        hideActions()
    }

    @discardableResult func dismiss() -> Bool {
        let handled = hasSelection || result != nil
        anchor = nil
        selectedText = ""
        highlights = []
        closeResult()
        hideActions()
        needsDisplay = true
        if window?.firstResponder === self {
            window?.makeFirstResponder(superview?.acceptsFirstResponder == true ? superview : nil)
        }
        return handled
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, !selectedText.isEmpty,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "c" {
            copySelection()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, dismiss() { return }
        super.keyDown(with: event)
    }
}
