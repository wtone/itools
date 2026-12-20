import AppKit
import Combine
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import IToolsCore

final class CaptureService: ObservableObject {
    @Published var document = AnnotationDocument() {
        didSet { if document !== oldValue { observeEditor() } }
    }
    private weak var savedImage: NSImage?
    private var savedMarks: [Annotation] = []
    var hasUnsavedChanges: Bool {
        document.image != nil && (document.image !== savedImage || document.marks != savedMarks)
    }

    private func setDocument(_ next: AnnotationDocument, saved: Bool) {
        document = next
        savedImage = saved ? next.image : nil
        savedMarks = saved ? next.marks : []
    }

    // A global screenshot can finish while the main editor still has a draft.
    private func receiveCapture(_ result: AnnotationDocument, saved: Bool) {
        if !hasUnsavedChanges { setDocument(result, saved: saved) }
    }
    private var editorChanges: AnyCancellable?
    private(set) var editorRevision = 0
    private var textWasEdited = false
    private(set) var recognitionBoxes: [CGRect] = []
    @Published private(set) var recognizedText = ""
    @Published private(set) var recognizedCodes: [String] = []
    @Published private(set) var recognitionOutdated = false
    @Published var previousTextDraft: String?
    @Published var busy = false
    @Published var recent: [URL] = []
    @Published var pickedColor = ""
    var scrollingController: ScrollingCaptureController? { regionController?.scrollingController }
    private var regionController: RegionCaptureController?
    private var process: Process?
    @Published private(set) var pins: [PinnedImagePanel] = []
    @Published private(set) var hiddenPins: Set<ObjectIdentifier> = []
    private(set) var pinList: PinListPanel?
    private(set) weak var lessonPin: PinnedImagePanel?
    private(set) var resultPanel: QuickResultPanel?
    private(set) var resultEditors: [PinnedImagePanel] = []
    var chooseExportDestination = CaptureService.exportDestination
    private(set) var recognitionPanel: FloatingToolPanel?
    private var panelFollowsEditor = false
    var onShow: (() -> Void)?
    var folder: URL { Storage.url("Captures") }
    init() { observeEditor(); refreshRecent() }

    private func observeEditor() {
        invalidateRecognition()
        recognitionOutdated = false
        previousTextDraft = nil
        editorChanges = document.$image.dropFirst().map { _ in () }
            .merge(with: document.$marks.dropFirst().map { _ in () })
            .sink { [weak self] in self?.invalidateRecognition() }
    }

    private func invalidateRecognition() {
        editorRevision &+= 1
        recognitionBoxes = []
        if panelFollowsEditor {
            if recognitionPanel?.isVisible == true { NoticeCenter.shared.success("图片已修改，请重新识别并核对") }
            recognitionPanel?.close()
            recognitionPanel = nil
            panelFollowsEditor = false
        }
        guard !recognizedText.isEmpty || !recognizedCodes.isEmpty else { return }
        recognizedCodes = []
        if textWasEdited && !recognizedText.isEmpty { previousTextDraft = recognizedText }
        textWasEdited = false
        recognizedText = ""
        recognitionOutdated = true
    }

    func editRecognizedText(_ text: String, revision: Int) {
        guard revision == editorRevision, text != recognizedText else { return }
        if recognizedText.filter(\.isNewline).count != text.filter(\.isNewline).count { recognitionBoxes = [] }
        recognizedText = text
        textWasEdited = true
    }
    func refreshRecent() { recent = Self.recentImages(in: folder) }

    static func recentImages(in directory: URL, created: (URL) -> Date? = {
        try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate
    }) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let dated: [(URL, Date)] = files.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .map { url -> (URL, Date) in
                if let date = created(url) { return (url, date) }
                let name = url.deletingPathExtension().lastPathComponent
                let timestamp = name.hasPrefix("Long-") || name.hasPrefix("Shot-") ? String(name.dropFirst(5)) : ""
                return (url, fallback.date(from: timestamp) ?? .distantPast)
            }
        let ordered = dated.sorted { a, b in
            if a.1 == b.1 { return a.0.lastPathComponent > b.0.lastPathComponent }
            return a.1 > b.1
        }
        return ordered.map { $0.0 }
    }
    func capture(fullScreen: Bool = false, delay: Int = 0, ocr: Bool = false, pasteboard: NSPasteboard = .general) {
        guard !busy, Permissions.requireScreen(for: fullScreen || delay > 0 ? .capture : ocr ? .text : .select) else { return }
        guard !RegionSelector.shared.isSelecting else { NoticeCenter.shared.success("请先完成当前区域选择"); return }
        QuickResultPanel.dismissAll()
        pinList?.close()
        recognitionPanel?.close()
        busy = true
        if !fullScreen {
            let controller = RegionCaptureController(); regionController = controller
            controller.begin(delay: delay, allowScrolling: !ocr) { [weak self] result in
                guard let self = self else { return }
                self.regionController = nil
                guard let result = result else { self.busy = false; NoticeCenter.shared.success("已取消截图，原图片和剪贴板保留"); return }
                let document = result.document, disposition = result.disposition
                self.busy = false
                do {
                    try self.acceptRegionCapture(document, scrollingFrames: result.scrollingFrames, disposition: disposition,
                                                 pasteboard: pasteboard, sourceFrame: result.frame, showResult: !ocr)
                    if ocr && disposition != .recognitionOnly { self.recognize(presentResult: true, source: document, pasteboard: pasteboard) }
                } catch { NoticeCenter.shared.report(error) }
            }
            return
        }
        let wasHidden = NSApp.isHidden
        NSApp.windows.first { $0.identifier == AppDelegate.mainWindowID }?.orderOut(nil)
        NSApp.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(max(0, delay)) + 0.3) { [weak self] in
            guard let self = self else { return }
            do {
                try FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
                let url = self.folder.appendingPathComponent("Shot-" + Self.timestamp() + ".png")
                let task = Process(); self.process = task
                task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                task.arguments = (fullScreen ? ["-x", "-m"] : ["-x", "-i"]) + [url.path]
                task.standardError = FileHandle.nullDevice
                task.terminationHandler = { [weak self] process in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        self.process = nil; self.busy = false
                        if !wasHidden { NSApp.unhideWithoutActivation() }
                        if FileManager.default.fileExists(atPath: url.path), let image = NSImage(contentsOf: url) {
                            self.refreshRecent()
                            guard let result = self.acceptScreenshot(image, pasteboard: pasteboard) else { return }
                            if ocr { self.recognize(presentResult: true, source: result, pasteboard: pasteboard) }
                            else if let screen = NSScreen.screens.first {
                                self.offerResult(image: image, file: url, source: result, pasteboard: pasteboard,
                                                 frame: screen.frame, frames: nil)
                            }
                            NoticeCenter.shared.success("截图已自动复制，可直接粘贴或继续标注")
                        } else if process.terminationStatus != 0 && process.terminationStatus != 1 {
                            NoticeCenter.shared.report(UserFacingError("截图失败，请检查屏幕录制权限后重试。"))
                        } else { NoticeCenter.shared.success("已取消截图") }
                    }
                }
                try task.run()
            } catch {
                self.process = nil; self.busy = false
                if !wasHidden { NSApp.unhideWithoutActivation() }
                NoticeCenter.shared.report(error)
            }
        }
    }
    /// Preserve editable objects after finishing the overlay; only the saved/clipboard PNG is flattened.
    func acceptRegionCapture(_ result: AnnotationDocument, scrollingFrames: Int? = nil, disposition: CaptureDisposition = .saveAndCopy,
                             pasteboard: NSPasteboard = .general, sourceFrame: CGRect? = nil, showResult: Bool = true,
                             write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) },
                             copy: (Data, NSPasteboard) -> Bool = { $1.clearContents(); return $1.setData($0, forType: .png) }) throws {
        if disposition == .recognitionOnly {
            recognize(presentResult: true, source: result, pasteboard: pasteboard)
            return
        }
        let prefix = (scrollingFrames ?? 1) > 1 ? "Long-" : "Shot-"
        let url = folder.appendingPathComponent(prefix + Self.timestamp() + ".png")
        let image: NSImage, data: Data
        do {
            guard let rendered = result.render() else { throw UserFacingError("无法生成截图，请重试。") }
            image = rendered
            if disposition == .temporaryPin {
                showPin(image, source: result, pasteboard: pasteboard, from: sourceFrame, temporary: true)
                NoticeCenter.shared.success("已临时贴图，未保存或复制")
                return
            }
            guard let png = image.png else { throw UserFacingError("无法生成截图，请重试。") }
            data = png
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try write(data, url)
        } catch {
            if disposition != .temporaryPin, let original = result.image {
                let editor = resultEditor(image: original, source: result, pasteboard: pasteboard, frame: sourceFrame)
                editor.editCopy(recovering: result) { [weak self, weak editor] draft, _ in
                    guard let url = self?.chooseExportDestination() else { return }
                    NoticeCenter.shared.perform {
                        try Self.exportImage(draft, to: url)
                        editor?.close()
                    }
                }
            }
            throw error
        }
        resultPanel?.close()
        receiveCapture(result, saved: true)
        refreshRecent()
        if disposition == .pin { showPin(image, source: result, pasteboard: pasteboard, from: sourceFrame) }
        guard copy(data, pasteboard) else {
            let panel = QuickResultPanel(image: image, file: url, title: "截图已保存，复制失败", primary: "访达中显示",
                                         primarySymbol: "folder", secondary: "重新复制", secondarySymbol: "doc.on.doc", duration: 15)
            panel.onPrimary = { _ in NSWorkspace.shared.activateFileViewerSelecting([url]) }
            panel.onSecondary = { _ in Self.copyImage(image, to: pasteboard) }
            panel.onDismiss = { [weak self] in self?.resultPanel = nil }
            resultPanel = panel
            panel.present(from: sourceFrame, avoiding: pins.filter(\.isVisible).map(\.frame))
            throw UserFacingError("复制失败，截图已保存到 \(url.path)")
        }
        if disposition == .saveAndCopy, showResult, let sourceFrame {
            offerResult(image: image, file: url, source: result, pasteboard: pasteboard, frame: sourceFrame, frames: scrollingFrames)
        }
        if let frames = scrollingFrames {
            NoticeCenter.shared.success(frames > 1 ? "长截图已保存并复制（\(frames) 段）" : "已保存并复制当前区域；尚未追加滚动画面")
        } else { NoticeCenter.shared.success("截图已保存并复制，标注仍可编辑") }
    }
    private func resultEditor(image: NSImage, source: AnnotationDocument, pasteboard: NSPasteboard, frame: CGRect?) -> PinnedImagePanel {
        let editor = PinnedImagePanel(image: image, source: source, pasteboard: pasteboard, sourceFrame: frame)
        resultEditors.append(editor)
        editor.onClose = { [weak self, weak editor] in self?.resultEditors.removeAll { $0 === editor } }
        return editor
    }
    private func offerResult(image: NSImage, file: URL, source: AnnotationDocument, pasteboard: NSPasteboard,
                             frame: CGRect, frames: Int?) {
        let title = (frames ?? 0) > 1 ? "长截图已复制 · \(frames ?? 0) 段" : "截图已复制"
        let panel = QuickResultPanel(image: image, file: file, title: title, primary: "贴图", primarySymbol: "pin",
                                     secondary: "补标注", secondarySymbol: "pencil.tip")
        let snapshot = AnnotationDocument()
        snapshot.image = source.image; snapshot.marks = source.marks
        panel.onDismiss = { [weak self] in self?.resultPanel = nil }
        panel.onPrimary = { [weak self] rect in self?.showPin(image, source: snapshot, pasteboard: pasteboard, from: rect) }
        panel.onSecondary = { [weak self] rect in
            guard let self else { return }
            let editor = self.resultEditor(image: image, source: snapshot, pasteboard: pasteboard, frame: rect)
            editor.editCopy { [weak self, weak editor] draft, pin in
                guard let self, let editor else { return }
                NoticeCenter.shared.perform {
                    try self.acceptRegionCapture(draft, scrollingFrames: frames, disposition: pin ? .pin : .saveAndCopy,
                                                 pasteboard: pasteboard, sourceFrame: editor.frame)
                }
                editor.close()
            }
        }
        resultPanel = panel
        panel.present(from: frame, avoiding: pins.filter(\.isVisible).map(\.frame))
    }
    func cancelRegionCapture() { regionController?.cancel() }
    @discardableResult
    func acceptScreenshot(_ image: NSImage, pasteboard: NSPasteboard = .general) -> AnnotationDocument? {
        let result = AnnotationDocument(image: image)
        receiveCapture(result, saved: true)
        return Self.copyImage(result.render(), to: pasteboard) ? result : nil
    }
    func cancelLongCapture() { scrollingController?.cancel() }
    func openImage(_ url: URL? = nil, decide: () -> ReplacementChoice = { CaptureService.confirmReplacement() }) {
        guard !busy else { return }
        guard let file = url ?? Panels.chooseFiles(types: ["png", "jpg", "jpeg", "tiff", "heic", "gif"], multiple: false).first else { return }
        guard let image = NSImage(contentsOf: file), image.isValid else { NoticeCenter.shared.report(UserFacingError("无法打开这张图片。")); return }
        NoticeCenter.shared.perform { try replaceEditor(with: image, saved: true, decide: decide) }
    }

    enum ReplacementChoice { case export(URL), discard, cancel }

    static func confirmReplacement(action: String = "切换") -> ReplacementChoice {
        let alert = NSAlert()
        alert.messageText = "\(action)前要导出当前图片吗？"
        alert.informativeText = "当前图片还有未导出的修改。\(action)后将无法撤销这些修改。"
        alert.addButton(withTitle: "导出并\(action)…")
        alert.addButton(withTitle: "放弃改动").hasDestructiveAction = true
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let url = exportDestination() else { return .cancel }
            return .export(url)
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    func canLeaveEditor(decide: () -> ReplacementChoice) throws -> Bool {
        for window in NSApp.windows {
            if let canvas = (window.firstResponder as? InlineAnnotationTextView)?.superview as? CanvasView,
               canvas.document === document { canvas.commitInlineTextEditing() }
        }
        document.commitTextEditing()
        if hasUnsavedChanges {
            switch decide() {
            case .cancel: return false
            case .export(let url): try exportImage(to: url)
            case .discard: break
            }
        }
        return true
    }
    @discardableResult
    func replaceEditor(with image: NSImage, saved: Bool,
                       decide: () -> ReplacementChoice = { CaptureService.confirmReplacement() }) throws -> Bool {
        let next = AnnotationDocument(image: image)
        guard next.image != nil else { throw UserFacingError("无法打开这张图片。") }
        guard try canLeaveEditor(decide: decide) else { return false }
        setDocument(next, saved: saved)
        onShow?()
        return true
    }
    @discardableResult
    func copyImage(to pasteboard: NSPasteboard = .general) -> Bool {
        Self.copyImage(document.render(), to: pasteboard)
    }
    @discardableResult
    static func copyImage(_ image: NSImage?, to pasteboard: NSPasteboard) -> Bool {
        guard let data = image?.png else { NoticeCenter.shared.report(UserFacingError("无法生成图片，请重试。")); return false }
        pasteboard.clearContents()
        guard pasteboard.setData(data, forType: .png) else { NoticeCenter.shared.report(UserFacingError("未能复制图片，请重试。")); return false }
        NoticeCenter.shared.success("已复制图片"); return true
    }
    private static func exportDestination() -> URL? {
        Panels.save(name: "iTools-" + timestamp() + ".png", types: ["png", "jpg"])
    }
    func exportImage() {
        guard document.image != nil, let url = chooseExportDestination() else { return }
        NoticeCenter.shared.perform { try exportImage(to: url) }
    }
    func exportImage(to url: URL) throws {
        try Self.exportImage(document, to: url)
        savedImage = document.image
        savedMarks = document.marks
    }
    private static func exportImage(_ document: AnnotationDocument, to url: URL) throws {
        guard let cg = document.render()?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw UserFacingError("图片无法导出。") }
        let rep = NSBitmapImageRep(cgImage: cg)
        let data = rep.representation(using: url.pathExtension.lowercased() == "jpg" ? .jpeg : .png, properties: [.compressionFactor: 0.92])
        guard let data = data else { throw UserFacingError("图片编码失败。") }
        try data.write(to: url, options: .atomic)
        NoticeCenter.shared.success("图片已导出")
    }
    func pin() { pin(temporary: false) }
    func pin(temporary: Bool) {
        let disposition: CaptureDisposition = temporary ? .temporaryPin : .pin
        if let region = regionController { region.pinSelection(as: disposition); return }
        guard let image = document.render() else { return }
        showPin(image, source: document, temporary: temporary)
    }
    @discardableResult
    func pinRecentImage(_ url: URL, from frame: CGRect) -> Bool {
        guard let image = NSImage(contentsOf: url), image.isValid else {
            NoticeCenter.shared.report(UserFacingError("无法打开这张截图，文件可能已移动或删除。"))
            return false
        }
        showPin(image, source: AnnotationDocument(image: image), from: frame)
        return true
    }
    func pinClipboardImage(_ entry: ClipEntry, from frame: CGRect) -> Bool {
        guard entry.kind == .image, let data = entry.payload.first?.data, let original = NSImage(data: data),
              let pixels = original.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            NoticeCenter.shared.report(UserFacingError("无法读取这条剪贴板图片。"))
            return false
        }
        let image = NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
        showPin(image, source: AnnotationDocument(image: image), from: frame)
        return true
    }
    func pinLesson(from frame: CGRect?) {
        guard !busy, lessonPin == nil else { return }
        let image = PinLessonImage.sample
        lessonPin = showPin(image, source: AnnotationDocument(image: image), from: frame, temporary: true, overSource: true)
    }

    @discardableResult
    private func showPin(_ image: NSImage, source: AnnotationDocument, pasteboard: NSPasteboard = .general,
                         from frame: CGRect? = nil, temporary: Bool = false, overSource: Bool = false) -> PinnedImagePanel {
        pinList?.close()
        let panel = PinnedImagePanel(image: image, source: source, pasteboard: pasteboard, sourceFrame: frame, temporary: temporary)
        panel.listNumber = (pins.last?.listNumber ?? 0) + 1
        panel.place(among: pins, over: overSource ? frame : nil)
        panel.onClose = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.pinList?.close()
            if self.lessonPin === panel { self.lessonPin = nil }
            self.hiddenPins.remove(ObjectIdentifier(panel))
            self.pins.removeAll { $0 === panel }
        }
        pins.append(panel)
        panel.present(from: frame)
        return panel
    }

    var pinGroupAction: String {
        if hiddenPins.count == pins.count { return "恢复全部贴图" }
        return "隐藏全部贴图"
    }

    func showPinList() {
        guard !pins.isEmpty, !busy, !RegionSelector.shared.isSelecting else { return }
        pinList?.close()
        let list = PinListPanel(pins: pins, hidden: hiddenPins)
        list.onClose = { [weak self] in self?.pinList = nil }
        list.reveal = { [weak self] panel in
            guard let self, !self.busy, !RegionSelector.shared.isSelecting,
                  self.pins.contains(where: { $0 === panel }) else { return }
            if self.hiddenPins.remove(ObjectIdentifier(panel)) != nil {
                for other in self.pins where other !== panel && other.isVisible {
                    panel.resolveCover(by: other, among: self.pins)
                }
            }
            if panel.isShelved { panel.edge.restore() }
            panel.orderFrontRegardless()
        }
        pinList = list
        list.makeKeyAndOrderFront(nil)
    }

    func togglePins() {
        guard !pins.isEmpty else { NoticeCenter.shared.success("还没有贴图"); return }
        guard !busy, !RegionSelector.shared.isSelecting else { return }
        pinList?.close()
        if hiddenPins.count == pins.count {
            restoreHiddenPins()
        } else {
            hiddenPins = Set(pins.map(ObjectIdentifier.init))
            pins.forEach { $0.orderOut(nil) }
        }
    }

    func restoreHiddenPins() {
        guard !busy, !RegionSelector.shared.isSelecting else { return }
        pinList?.close()
        let visible = pins.filter { $0.isVisible && !hiddenPins.contains(ObjectIdentifier($0)) }
        for panel in pins where hiddenPins.contains(ObjectIdentifier(panel)) {
            for other in visible { panel.resolveCover(by: other, among: pins) }
            panel.orderFrontRegardless()
        }
        hiddenPins.removeAll()
    }
    func recognize(presentResult: Bool = false, source: AnnotationDocument? = nil, pasteboard: NSPasteboard = .general, translate: Bool = false) {
        let target = source ?? document
        guard !busy, let image = target.render()?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        // Screen OCR can run separately when the main editor has an unsaved draft.
        let followsEditor = target === document, revision = editorRevision
        busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try CaptureTextRecognition.recognize(image, includeCodes: true) }
            DispatchQueue.main.async {
                self.busy = false
                if followsEditor {
                    guard target === self.document else { return }
                    guard revision == self.editorRevision else { self.recognitionOutdated = true; return }
                }
                switch result {
                case .success(let recognition):
                    let text = recognition.text, boxes = recognition.lines.map(\.rect)
                    if followsEditor {
                        self.recognitionBoxes = boxes
                        self.recognitionOutdated = false
                        self.textWasEdited = false
                        self.recognizedText = text
                        self.recognizedCodes = recognition.codes
                    }
                    if presentResult {
                        self.presentRecognition(text, codes: recognition.codes, translate: translate && !text.isEmpty, followsEditor: followsEditor,
                                                allowCorrection: source == nil, boxes: boxes, source: image, pasteboard: pasteboard)
                    }
                    NoticeCenter.shared.success(text.isEmpty && recognition.codes.isEmpty ? "未识别到文字或二维码，试试更清晰的图片" : "识别完成，内容仅在本机处理")
                case .failure(let error): NoticeCenter.shared.report(error)
                }
            }
        }
    }
    func showRecognitionResult(translate: Bool = false, pasteboard: NSPasteboard = .general) {
        guard !recognizedText.isEmpty || !recognizedCodes.isEmpty, !recognitionOutdated else { return }
        let image = document.imageForRecognition()?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        presentRecognition(recognizedText, codes: recognizedCodes, translate: translate && !recognizedText.isEmpty, followsEditor: true,
                           allowCorrection: true, boxes: recognitionBoxes, source: image, pasteboard: pasteboard)
    }
    private func presentRecognition(_ text: String, codes: [String], translate: Bool, followsEditor: Bool,
                                    allowCorrection: Bool, boxes: [CGRect], source: CGImage?, pasteboard: NSPasteboard) {
        recognitionPanel?.close()
        panelFollowsEditor = followsEditor
        let revision = editorRevision
        let apply: ((String, String) -> Bool)? = allowCorrection && !text.isEmpty ? { [weak self] original, corrected in
            guard let self, revision == self.editorRevision, !self.recognitionOutdated, self.recognizedText == original else { return false }
            self.editRecognizedText(corrected, revision: revision)
            return true
        } : nil
        recognitionPanel = CaptureRecognitionPanel.makePanel(text: text, translate: translate, boxes: boxes, source: source,
                                                             codes: codes, pasteboard: pasteboard, applyCorrection: apply)
        recognitionPanel?.makeKeyAndOrderFront(nil)
    }
    func pickColor() {
        NSColorSampler().show { color in
            guard let color = color?.usingColorSpace(.sRGB) else { return }
            let text = String(format: "#%02X%02X%02X", Int(round(color.redComponent * 255)), Int(round(color.greenComponent * 255)), Int(round(color.blueComponent * 255)))
            self.pickedColor = text; copyText(text); NoticeCenter.shared.success("已复制颜色 " + text)
        }
    }
    func stitch() {
        guard !busy else { return }
        let urls = Panels.chooseFiles(types: ["png", "jpg", "jpeg"])
        guard urls.count >= 2 else { return }
        let images = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.compactMap { NSImage(contentsOf: $0) }
        guard images.count == urls.count else { NoticeCenter.shared.report(UserFacingError("有图片无法打开。")); return }
        NoticeCenter.shared.perform {
            let image = try Self.stitchedImage(images)
            guard try replaceEditor(with: image, saved: false) else { return }
            NoticeCenter.shared.success("已按文件名顺序纵向拼接，可继续标注或导出")
        }
    }
    static func stitchedImage(_ sources: [NSImage], removeOverlap: Bool = false) throws -> NSImage {
        let images = sources.compactMap { AnnotationDocument(image: $0).image }
        guard images.count == sources.count, images.count >= (removeOverlap ? 1 : 2) else { throw UserFacingError("请至少选择两张有效图片。") }
        guard images.count <= 50, images.reduce(CGFloat(0), { $0 + $1.size.width * $1.size.height }) <= 80_000_000 else {
            throw UserFacingError("长图过大，请完成当前长截图后分批截取。")
        }
        var overlaps = Array(repeating: 0, count: images.count)
        if removeOverlap, images.count > 1 {
            for index in 1..<images.count {
                overlaps[index] = matchingOverlap(images[index - 1], images[index])
            }
        }
        let width = images.map { $0.size.width }.max() ?? 0
        let height = images.enumerated().reduce(CGFloat(0)) { $0 + $1.element.size.height - CGFloat(overlaps[$1.offset]) }
        guard width.isFinite, height.isFinite, width > 0, height > 0, width * height <= 80_000_000 else {
            throw UserFacingError("拼接后的图片过大，请减少图片数量。")
        }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { throw UserFacingError("无法创建拼接图片，请检查可用内存。") }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor.clear.setFill(); NSRect(x: 0, y: 0, width: width, height: height).fill(using: .copy)
        var y = height
        for (index, image) in images.enumerated() {
            let visibleHeight = image.size.height - CGFloat(overlaps[index])
            guard visibleHeight > 0 else { continue }
            y -= visibleHeight
            image.draw(in: NSRect(x: 0, y: y, width: image.size.width, height: visibleHeight),
                       from: NSRect(x: 0, y: 0, width: image.size.width, height: visibleHeight), operation: .sourceOver, fraction: 1)
        }
        let image = NSImage(size: NSSize(width: width, height: height)); image.addRepresentation(rep)
        return image
    }
    /// Match exact screen pixels; ambiguous or changing content is kept rather than discarded.
    private static func matchingOverlap(_ previous: NSImage, _ next: NSImage) -> Int {
        guard let a = previous.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let b = next.cgImage(forProposedRect: nil, context: nil, hints: nil), a.width == b.width else { return 0 }
        func pixels(_ image: CGImage) -> [UInt8]? {
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return true
            }
            return ok ? bytes : nil
        }
        guard let left = pixels(a), let right = pixels(b) else { return 0 }
        let row = a.width * 4
        for overlap in stride(from: min(a.height, b.height), through: 32, by: -1) {
            let start = (a.height - overlap) * row
            // First/last rows cheaply reject non-matches; full comparison prevents false deduplication.
            guard left[start..<start + row].elementsEqual(right[0..<row]),
                  left[(a.height - 1) * row..<a.height * row].elementsEqual(right[(overlap - 1) * row..<overlap * row]) else { continue }
            if left[start..<a.height * row].elementsEqual(right[0..<overlap * row]) { return overlap }
        }
        return 0
    }
    static func timestamp() -> String { let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"; return f.string(from: Date()) }
}
extension NSImage {
    var png: Data? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}
