import AppKit
import SwiftUI

/// Uses Vision's original lines. A change to the line structure invalidates their positions.
struct CaptureReviewEditor: NSViewRepresentable {
    @Binding var text: String
    let boxes: [CGRect]
    let highlight: (CGRect?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let editor = scroll.documentView as! NSTextView
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 1, height: 4)
        editor.setAccessibilityLabel("提取文字")
        editor.string = text
        context.coordinator.style(editor)
        editor.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView, editor.string != text, !editor.hasMarkedText() else { return }
        editor.string = text
        context.coordinator.style(editor)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CaptureReviewEditor
        private let original: String
        private var starts: [Int] = []
        private var canLocate = true

        init(_ parent: CaptureReviewEditor) {
            self.parent = parent
            original = parent.text
        }

        func style(_ editor: NSTextView) {
            let value = editor.string as NSString
            let layout = editor.layoutManager
            let all = NSRange(location: 0, length: value.length)
            layout?.removeTemporaryAttribute(.underlineStyle, forCharacterRange: all)
            starts.removeAll(keepingCapacity: true)
            var start = 0
            while start < value.length {
                let range = value.lineRange(for: NSRange(location: start, length: 0))
                starts.append(start)
                let line = value.substring(with: range) as NSString
                if line.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\%0123456789")).location != NSNotFound {
                    for i in 0..<line.length where [48, 49, 73, 79, 108].contains(line.character(at: i)) {
                        layout?.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue,
                                                       forCharacterRange: NSRange(location: start + i, length: 1))
                    }
                }
                start = NSMaxRange(range)
            }
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            if let replacementString, affectedCharRange.location != NSNotFound,
               replacementString.contains(where: \.isNewline) ||
                (textView.string as NSString).substring(with: affectedCharRange).contains(where: \.isNewline) {
                canLocate = false
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            if editor.string == original { canLocate = true }
            parent.text = editor.string
            if !editor.hasMarkedText() { style(editor) }
            review(editor)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView, editor.string == parent.text else { return }
            review(editor)
        }

        private func review(_ editor: NSTextView) {
            let caret = editor.selectedRange().location
            guard canLocate, caret != NSNotFound, let row = starts.lastIndex(where: { $0 <= caret }),
                  parent.boxes.indices.contains(row) else { parent.highlight(nil); return }
            parent.highlight(parent.boxes[row])
        }
    }
}
