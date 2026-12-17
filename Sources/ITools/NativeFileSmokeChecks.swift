import AppKit
import IToolsCore

enum NativeFileSmokeChecks {
    /// The CLI cannot read the protected system Trash without Full Disk Access.
    /// Isolate repeatable recycling tests to their own fixture tree instead.
    static func recycleFixtures(_ sources: [URL], in root: URL, completion: ([URL: URL], Error?) -> Void) {
        var moved: [URL: URL] = [:]
        do {
            let base = root.standardizedFileURL.appendingPathComponent("RecycleFixtures", isDirectory: true)
            guard sources.allSatisfy({ $0.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") }) else {
                throw UserFacingError("Test recycle rejected a non-fixture path")
            }
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            for source in sources {
                let destination = base.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
                try FileManager.default.moveItem(at: source, to: destination); moved[source] = destination
            }
            completion(moved, nil)
        } catch { completion(moved, error) }
    }
    static func run(destination: URL) throws {
        let board = NSPasteboard(name: .init("itools-native-smoke-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let generalBefore = NSPasteboard.general.changeCount
        let clipboard = NativeFileClipboard(board)
        let a = destination.appendingPathComponent("原始 文件.txt"), b = destination.appendingPathComponent("另一个文件.md")
        guard clipboard.write([a, b]), clipboard.files == [a, b] else { throw UserFacingError("Native smoke: file URL pasteboard round trip failed") }
        let beforeMove = board.changeCount
        clipboard.didMove([a], from: [a, b], changeCount: beforeMove)
        guard clipboard.files == [b] else { throw UserFacingError("Native smoke: partial move lost remaining files") }
        let beforeExternalCopy = board.changeCount
        board.clearContents(); board.setString("new external clipboard", forType: .string)
        clipboard.didMove([b], from: [b], changeCount: beforeExternalCopy)
        guard board.string(forType: .string) == "new external clipboard", clipboard.files.isEmpty else {
            throw UserFacingError("Native smoke: stale cut overwrote a newer clipboard")
        }
        // A file copied by Finder has no iTools marker or cut session.
        board.clearContents(); board.writeObjects([b as NSURL])
        guard clipboard.files == [b] else { throw UserFacingError("Native smoke: external file copy was not accepted") }
        guard NSPasteboard.general.changeCount == generalBefore else { throw UserFacingError("Native smoke: user's clipboard changed") }
        for (name, panel) in [("rename-single", FileRenamePanel(files: [a])), ("rename-batch", FileRenamePanel(files: [a,b])),
                              ("rename-repair", FileRenamePanel(files: [a,b], repair: true))] {
            let view = panel.renderPreview()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw UserFacingError("Native smoke: rename preview cannot render") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name + ".png"))
        }
        let folder = destination.appendingPathComponent("rename-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let conflict = try FileOperations.create(in: folder, name: "文件-101.pdf")
        let files = (1...101).map { folder.appendingPathComponent("source-\($0).pdf") }
        let panel = FileRenamePanel(files: files)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(panel.renderPreview())
        guard let preview = views.compactMap({ $0 as? NSTextView }).first(where: { $0.string.hasPrefix("共 101 项，1 项名称冲突") }),
              let index = preview.string.range(of: "第 101 项"),
              preview.textStorage?.attribute(.link, at: NSRange(index, in: preview.string).location, effectiveRange: nil) as? URL == conflict,
              let button = views.compactMap({ $0 as? NSButton }).first(where: { $0.title == "重命名" }), !button.isEnabled else {
            throw UserFacingError("Smoke: rename conflict outside preview limit was not linked or did not prevent confirmation")
        }
        try FileManager.default.removeItem(at: conflict)
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        guard button.isEnabled, !preview.string.contains("名称冲突") else { throw UserFacingError("Smoke: resolved conflict still blocks rename") }
        print("PASS: item 101 blocks rename, links to the conflicting file above the preview and clears on recheck")
        print("PASS: native file pasteboard round trip, partial move, external Finder-style copy, stale-cut invalidation; user's clipboard untouched; single-panel rename/repair renders")
    }
}
