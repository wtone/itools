import AppKit
import SwiftUI
import IToolsCore

enum ClipboardAttachmentSmokeChecks {
    static func run(shortcuts: ShortcutManager, destination: URL) throws {
        let domain = "itools.clipboard.attachments." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        let board = NSPasteboard.withUniqueName()
        let service = ClipboardService(defaults: defaults, pasteboard: board)
        let original = service.entries
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(domain, isDirectory: true)
        defer {
            service.stop()
            service.entries = original
            service.persist(); service.flush()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: root)
        }
        service.entries = []
        let name = "报价单.pdf"
        func file(in folder: String) throws -> URL {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return try FileOperations.create(in: directory, name: name)
        }
        func record(_ urls: [URL]) throws -> ClipEntry {
            board.clearContents()
            guard board.writeObjects(urls as [NSURL]) else { throw UserFacingError("Smoke: private attachment fixture failed") }
            service.record(board, source: "fixture")
            guard let entry = service.entries.first(where: { $0.fileURLs == urls }) else {
                throw UserFacingError("Smoke: original attachment URLs not retained")
            }
            return entry
        }
        let a = try file(in: "客户 A"), b = try file(in: "客户 B")
        let first = try record([a])
        guard first.previewText(showFoldersFor: service.repeatedFileNames) == name else {
            throw UserFacingError("Smoke: a unique attachment lost its compact name")
        }
        let second = try record([b])
        let panel = ClipboardPanelState(service: service)
        service.filter = name
        panel.query = "客户 B"
        guard service.visible.count == 2, panel.items == [second],
              service.history(query: domain, kind: "文件", group: "全部").isEmpty else {
            throw UserFacingError("Smoke: attachment search cannot distinguish parent folders or exposes ancestor paths")
        }
        for (entry, file) in [(first, a), (second, b)] {
            let summary = file.deletingLastPathComponent().lastPathComponent + " › " + name
            guard entry.text == name, entry.previewText(showFoldersFor: service.repeatedFileNames) == summary,
                  entry.previewText() == summary, entry.queuePreview == summary else {
                throw UserFacingError("Smoke: same-name cards, hover or queue lost the folder or exposed a full path")
            }
            service.enqueue(entry)
        }
        try ShortcutSmokeChecks.export(ClipboardPage(service: service, shortcuts: shortcuts, showPanel: {}),
                                       size: NSSize(width: 760, height: 490), name: "clipboard-attachment-folders", destination: destination)
        for file in [a, b] {
            service.submitNext { item, finish in finish(service.copy(item.entry, to: board, queued: true)) }
            let result = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
            guard result == [file] else { throw UserFacingError("Smoke: copied the wrong same-name queued attachment") }
        }
        let nested = try [file(in: "客户 A/待发"), file(in: "客户 B/待发")]
        let pair = try record(nested)
        let version = board.changeCount
        guard !pair.previewText().contains("客户"), !pair.queuePreview.contains("客户"),
              let alert = ClipboardAttachmentPaths(entry: pair).pathAlert(),
              let scroll = alert.accessoryView as? NSScrollView, let text = scroll.documentView as? NSTextView,
              text.string == nested.map(\.path).joined(separator: "\n\n"), !text.isEditable, board.changeCount == version else {
            throw UserFacingError("Smoke: explicit full paths unavailable or private attachment inspection changed clipboard")
        }
        let literal = ClipEntry(kind: .text, text: name, source: "fixture", payload: [])
        guard literal.previewText(showFoldersFor: service.repeatedFileNames) == name,
              literal.queuePreview == name, ClipboardAttachmentPaths(entry: literal).pathAlert() == nil else {
            throw UserFacingError("Smoke: attachment detail changed ordinary text")
        }
        print("PASS: same-name attachments show parent folders in search, hover and queue, explicit paths only, private copy preserves each URL")
    }
}
