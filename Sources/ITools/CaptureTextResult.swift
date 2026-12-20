import AppKit
import SwiftUI
import NaturalLanguage
import IToolsCore
#if canImport(Translation) && compiler(>=6.0)
import Translation
#endif

struct CaptureCodeResults: View {
    let text: String
    let codes: [String]
    let copy: (String, String) -> Void

    func copyCodes(includingText: Bool) {
        let parts = includingText ? [text] + codes : codes
        copy(parts.joined(separator: "\n\n"), includingText ? "正文和二维码" : "二维码内容")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("二维码（\(codes.count)）").font(.headline)
                Spacer()
                Button("复制二维码") { copyCodes(includingText: false) }
                if !text.isEmpty {
                    Button("复制正文和二维码") { copyCodes(includingText: true) }
                }
            }
            ScrollView {
                ForEach(codes.indices, id: \.self) { index in
                    Text(verbatim: codes[index]).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if index < codes.count - 1 { Divider() }
                }
            }.frame(minHeight: 30, maxHeight: text.isEmpty ? .infinity : 60)
        }
    }
}

struct CaptureTextResult: View {
    static let minimumWidth: CGFloat = 360
    struct TranslationInput {
        let text: String
        let identifier: TranslationIdentifier?
        let source: String?

        init(_ text: String) {
            self.text = text
            identifier = TranslationIdentifier(text)
            source = identifier == nil ? CaptureTextResult.source(for: text) : "en"
        }

        var content: String { identifier?.words ?? text }
    }

    let codes: [String]
    let applyCorrection: ((String, String) -> Bool)?
    @State private var appliedText: String
    @State private var text: String
    @State private var input: TranslationInput
    private let pasteboard: NSPasteboard
    private let close: () -> Void
    private let closeAfterCopy: Bool
    private let boxes: [CGRect]
    private let source: CGImage?
    private let highlight: (CGRect?) -> Void
    @State private var preview: CGImage?
    @State private var translating: Bool
    @State private var toEnglish: Bool
    @State private var confirmingGoogle = false
    @State private var feedback = ""

    init(text: String, translate: Bool, pasteboard: NSPasteboard, closeAfterCopy: Bool = false,
         boxes: [CGRect] = [], source: CGImage? = nil, codes: [String] = [], applyCorrection: ((String, String) -> Bool)? = nil,
         highlight: @escaping (CGRect?) -> Void = { _ in }, close: @escaping () -> Void) {
        self.codes = codes
        self.applyCorrection = applyCorrection
        _appliedText = State(initialValue: text)
        self.boxes = boxes
        self.source = source
        self.highlight = highlight
        _text = State(initialValue: text)
        self.pasteboard = pasteboard
        self.close = close
        self.closeAfterCopy = closeAfterCopy
        _translating = State(initialValue: translate)
        let input = TranslationInput(text)
        _input = State(initialValue: input)
        _toEnglish = State(initialValue: input.source?.hasPrefix("zh") == true)
    }

    // Translation's automatic detection can reject selections as short as “文字” or “Copy”.
    static func source(for text: String) -> String? {
        // A path such as /Applications can outweigh the surrounding Chinese in a short sentence.
        let sample = String(text.prefix(512)).replacingOccurrences(
            of: #"(?<![A-Za-z0-9_.:/@-])(?:[A-Za-z0-9_.~-]+)?(?:/[A-Za-z0-9_.-]+)+"#,
            with: " ", options: .regularExpression)
        let language = NLLanguageRecognizer.dominantLanguage(for: sample)
        if language == .traditionalChinese { return "zh-Hant" }
        if language == .simplifiedChinese { return "zh-Hans" }
        let letters = sample.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        if !letters.isEmpty && letters.count <= 16 {
            if letters.allSatisfy({ $0.properties.isIdeographic }) { return "zh-Hans" }
            if letters.allSatisfy({ $0.isASCII }) { return "en" }
        }
        return language == .english ? "en" : nil
    }

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func updateInput() {
        guard text != input.text else { return }
        let next = TranslationInput(text)
        if next.source != input.source { toEnglish = next.source?.hasPrefix("zh") == true }
        input = next
    }

    @ViewBuilder private var textArea: some View {
        if !appliedText.isEmpty {
            HStack {
                HoverTabs(first: "提取文字", second: "翻译", selection: $translating, delay: 140)
                    .frame(width: 148).disabled(confirmingGoogle)
                    .onChange(of: translating) { active in
                        if active { updateInput() }
                        feedback = ""
                    }
                Text("可编辑").font(.caption).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .overlay { WindowDragStrip().help("拖动标题移动窗口，拖动边缘或四角调整大小") }
                if closeAfterCopy && !translating {
                    Button("复制文字") { copy(text, label: "原文") }
                        .keyboardShortcut(.return, modifiers: .command).disabled(isEmpty)
                } else {
                    Button("复制原文") { copy(text, label: "原文") }.disabled(isEmpty)
                }
            }
            if !boxes.isEmpty {
                if let preview {
                    ScrollView(.horizontal) {
                        Image(decorative: preview, scale: 1).resizable().scaledToFit().frame(height: 32)
                            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.orange, lineWidth: 1.5))
                    }.frame(height: 36)
                } else {
                    Text("点按文字行核对原图 · 下划线提示易混字符").font(.caption).foregroundColor(.secondary)
                        .frame(height: source == nil ? nil : 36)
                }
            }
            CaptureReviewEditor(text: $text, boxes: boxes) { box in
                highlight(box)
                if let source { preview = box.flatMap { Self.previewLine($0, in: source) } }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("提取文字")
                .padding(5)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(CaptureStyle.line).allowsHitTesting(false))
                .onChange(of: text) { _ in
                    feedback = ""
                    confirmingGoogle = false
                }
            if translating {
                Divider()
                HStack {
                    Label("翻译", systemImage: "character.bubble").font(.headline)
                    Spacer()
                    HoverTabs(first: "简体中文", second: "英文", selection: $toEnglish, delay: 140)
                        .frame(width: 148)
                        .disabled(confirmingGoogle)
                        .onChange(of: toEnglish) { _ in feedback = "" }
                }
                translation.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .task(id: text) {
                        guard !isEmpty, text != input.text else { return }
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        guard !Task.isCancelled else { return }
                        updateInput()
                    }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            textArea
            if !codes.isEmpty {
                if appliedText.isEmpty {
                    Text("识别结果").font(.headline).frame(maxWidth: .infinity, alignment: .leading).overlay { WindowDragStrip() }
                } else { Divider() }
                CaptureCodeResults(text: text, codes: codes, copy: copy)
            }
            HStack {
                Text(feedback).font(.caption).foregroundColor(.secondary)
                Spacer()
                if let applyCorrection {
                    Button("应用校对") {
                        if applyCorrection(appliedText, text) {
                            appliedText = text
                            feedback = "已应用到主窗口"
                        } else {
                            feedback = "图片或原文已变化，请重新核对"
                        }
                    }.disabled(isEmpty || appliedText == text)
                }
                Button("关闭", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(16).frame(minWidth: Self.minimumWidth, maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
        .capturePanel()
        .ignoresSafeArea()
    }

    static func previewLine(_ box: CGRect, in image: CGImage) -> CGImage? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let rect = CGRect(x: box.minX * width, y: (1 - box.maxY) * height,
                          width: box.width * width, height: box.height * height)
        return image.cropping(to: rect.insetBy(dx: -3, dy: -3).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height)))
    }

    fileprivate static func readableText(_ value: String) -> some View {
        ScrollView {
            Text(verbatim: value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: .infinity)
    }

    private func copy(_ value: String, label: String) {
        pasteboard.clearContents()
        guard pasteboard.setString(value, forType: .string) else { feedback = "复制失败，请重试"; return }
        feedback = "已复制" + label
        if closeAfterCopy && !translating { close() }
    }

    @ViewBuilder private var translation: some View {
        if isEmpty {
            Text("输入文字后自动翻译").foregroundColor(.secondary)
        } else if text != input.text {
            Text("等待输入完成…").foregroundColor(.secondary)
        } else if let identifier = input.identifier, toEnglish {
            let expanded = identifier.formatted(identifier.words)
            VStack(alignment: .leading, spacing: 6) {
                Self.readableText(expanded)
                Button("复制英文") { copy(expanded, label: "英文") }.buttonStyle(.borderedProminent)
            }
        } else if confirmingGoogle {
            VStack(alignment: .leading, spacing: 8) {
                if let identifier = input.identifier {
                    Text("确认后，浏览器只会将拆分后的英文「\(identifier.words)」发送给 Google 翻译。")
                } else {
                    Text("确认后，浏览器会将上方原文发送给 Google 翻译。图片不会发送。")
                }
                if RegionCaptureController.active != nil { Text("结束截图后可查看浏览器。").font(.caption) }
                HStack {
                    Button("取消") { confirmingGoogle = false }
                    Button("同意并打开 Google 翻译") { openGoogle() }
                }
            }
        } else {
            #if canImport(Translation) && compiler(>=6.0)
            if #available(macOS 15, *) {
                CaptureSystemTranslation(text: input.content, identifier: input.identifier,
                    source: input.source.map { Locale.Language(identifier: $0) }, toEnglish: toEnglish,
                    copy: { copy($0, label: "译文") }, fallback: { confirmingGoogle = true })
                    .id(toEnglish)
                    .id(input.text)
            } else { legacyTranslation }
            #else
            legacyTranslation
            #endif
        }
    }

    private var legacyTranslation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本机翻译需要 macOS 15 或更高版本。").foregroundColor(.secondary)
            Button("使用 Google 翻译…") { confirmingGoogle = true }
        }
    }

    private func openGoogle() {
        guard let url = LinkTools.translationURL(text: input.content, source: input.source ?? "auto",
                                                target: toEnglish ? "en" : "zh-CN") else {
            feedback = "无法生成翻译链接"; return
        }
        guard NSWorkspace.shared.open(url) else {
            feedback = "无法打开翻译链接，请尝试选择较短的文字"; return
        }
        close()
    }
}

#if canImport(Translation) && compiler(>=6.0)
@available(macOS 15, *)
private struct CaptureSystemTranslation: View {
    let text: String
    let identifier: TranslationIdentifier?
    let source: Locale.Language?
    let toEnglish: Bool
    let copy: (String) -> Void
    let fallback: () -> Void
    @State private var result = ""
    @State private var failure = ""
    @State private var needsDownload = false
    @State private var allowDownload = false

    var body: some View {
        let target = Locale.Language(identifier: toEnglish ? "en" : "zh-Hans")
        VStack(alignment: .leading, spacing: 6) {
            if !result.isEmpty {
                CaptureTextResult.readableText(result)
                Button("复制译文") { copy(result) }.buttonStyle(.borderedProminent)
            } else if !failure.isEmpty {
                Text(failure).foregroundColor(.secondary)
                HStack {
                    if needsDownload {
                        Button("下载语言包并翻译") {
                            failure = ""; allowDownload = true
                        }
                    }
                    Button("使用 Google 翻译…", action: fallback)
                }
            } else {
                ProgressView(allowDownload ? "正在准备语言包…" : "正在本机翻译…").controlSize(.small)
            }
        }
        .translationTask(source: source, target: target) { session in
            do {
                let availability = LanguageAvailability()
                let status: LanguageAvailability.Status
                if let source { status = await availability.status(from: source, to: target) }
                else { status = try await availability.status(for: text, to: target) }
                guard !Task.isCancelled else { return }
                if status == .unsupported {
                    failure = "系统不支持此语言组合，请切换目标语言。"
                    return
                }
                if status == .supported && !allowDownload {
                    needsDownload = true
                    failure = "下载 Apple 语言包后，即可在本机离线翻译。"
                    return
                }
                let response = try await session.translate(text)
                guard !Task.isCancelled else { return }
                if response.targetText.isEmpty {
                    failure = "未能得到译文，请尝试选择其他文字。"
                } else {
                    result = identifier?.formatted(response.targetText) ?? response.targetText
                }
            } catch {
                guard !Task.isCancelled else { return }
                needsDownload = false
                failure = allowDownload ? "语言包未就绪，或本机翻译未完成。" : "无法识别原文语言或完成本机翻译，请尝试选择其他文字。"
            }
        }.id(allowDownload)
    }
}
#endif
