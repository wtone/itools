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
    static func verifyScanScope(_ destination: URL) throws {
        let fm = FileManager.default
        let folder = destination.appendingPathComponent("scan-\(UUID())", isDirectory: true)
        let a = folder.appendingPathComponent("A", isDirectory: true)
        let b = folder.appendingPathComponent("B", isDirectory: true)
        try fm.createDirectory(at: a, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: b, withIntermediateDirectories: true)
        let movie = a.appendingPathComponent("交付.mov"), other = a.appendingPathComponent("其他素材.mov")
        let second = b.appendingPathComponent("交付.mov")
        for (file, size) in [(movie, 1), (other, 99), (second, 7)] { try Data(count: size).write(to: file) }
        let files = FileService()
        func complete() throws {
            let deadline = Date().addingTimeInterval(5)
            while files.working && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            guard !files.working else { throw UserFacingError("Smoke: directory scan timed out") }
        }
        files.selection = [movie]
        let scope = files.scanScope
        guard scope.title == "扫描所在文件夹", scope.detail.contains(a.path) else { throw UserFacingError("Smoke: missing scan path") }
        files.scanDisk(preview: scope)
        try complete()
        guard files.scanEntries.reduce(0, { $0 + $1.bytes }) == 100 else { throw UserFacingError("Smoke: folder total mismatch") }
        files.selection = [movie, other, second]
        var paths: [String] = []
        files.scanDisk(choose: { paths = $0; return nil })
        guard !files.working, paths == [a.path, b.path], files.scanSummary.contains(a.path) else {
            throw UserFacingError("Smoke: scan cancellation changed results or included duplicate roots")
        }
        files.scanDisk(choose: { _ in 1 })
        try complete()
        guard files.scanSummary.contains(b.path), files.scanEntries.map(\.bytes) == [7] else {
            throw UserFacingError("Smoke: did not respect explicit folder selection")
        }
        files.selection = [a]
        guard files.scanScope.title == "扫描此目录" else { throw UserFacingError("Smoke: wrong directory label") }
        files.scanDisk()
        files.scanCancellation?.cancel()
        try complete()
        guard files.scanSummary.contains("部分结果"), files.scanSummary.contains(a.path) else { throw UserFacingError("Smoke: missing partial scan notice") }
        print("PASS: selected file previews entire folder and 1+99 total, mixed roots require an explicit choice, cancellation marks partial results")
    }

    static func verifyDeletion() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let files = try (1...14).map { index -> URL in
            let folder = root.appendingPathComponent("项目归档-待核对的原始素材文件夹-客户-\(index)", isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            return try FileOperations.create(in: folder, name: "原片.jpg", data: Data(folder.path.utf8))
        }
        let selected = Array(files.prefix(13)), control = files[13]
        let service = FileService()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for batch in [[selected[0]], selected] {
            service.selection = batch
            var reviewed = false
            service.permanentlyDelete { panel in
                let views = descendants(panel.renderPreview())
                guard let paths = views.compactMap({ $0 as? NSTextView }).first(where: { $0.string.contains(batch[0].path) }),
                      paths.isSelectable, !paths.isEditable, paths.enclosingScrollView?.hasVerticalScroller == true,
                      paths.string.components(separatedBy: "\n") == batch.map({ "定位　" + $0.path }) else { return false }
                let last = (paths.string as NSString).range(of: "定位", options: .backwards)
                paths.scrollRangeToVisible(last)
                reviewed = paths.textStorage?.attribute(.link, at: last.location, effectiveRange: nil) as? URL == batch.last
                    && (batch.count == 1 || (paths.enclosingScrollView?.contentView.bounds.minY ?? 0) > 0)
                return false
            }
            guard reviewed, !service.working, service.selection == batch else {
                throw UserFacingError("Smoke: deletion preview truncated paths, lost Finder links or ignored cancellation")
            }
            for file in files {
                guard try Data(contentsOf: file) == Data(file.deletingLastPathComponent().path.utf8) else {
                    throw UserFacingError("Smoke: cancelling deletion modified a fixture")
                }
            }
        }
        service.permanentlyDelete { _ in true }
        let deadline = Date().addingTimeInterval(5)
        while service.working && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard !service.working, service.selection.isEmpty, service.operationIssues.isEmpty,
              selected.allSatisfy({ !AdvancedFiles.exists($0) }),
              try Data(contentsOf: control) == Data(control.deletingLastPathComponent().path.utf8) else {
            throw UserFacingError("Smoke: permanent deletion did not match the reviewed paths")
        }
        print("PASS: single and 13-item deletion previews, cancellable full paths, last Finder link and unselected namesake preserved")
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
        let originals = try ["原片-A.jpg", "原片-B.jpg"].map { try FileOperations.create(in: folder, name: $0) }
        let plan = try FileOperations.renamePlan(originals, prefix: "shot-", start: 1)
        do {
            try FileOperations.executeRename(plan) { _, target in
                guard target == plan[1].1 else { return }
                _ = try FileOperations.create(in: folder, name: originals[0].lastPathComponent)
                _ = try FileOperations.create(in: folder, name: target.lastPathComponent)
            }
            throw UserFacingError("Smoke: rename ignored a late destination conflict")
        } catch let error as RenameRollbackError {
            let recovery = RenameRecoveryPanel(error)
            let views = descendants(recovery.renderPreview())
            guard let actual = error.unrestored.first?.current,
                  let paths = views.compactMap({ $0 as? NSTextView }).first(where: { $0.string.contains(originals[0].path) }),
                  paths.isSelectable, paths.string.contains(actual.path), let range = paths.string.range(of: "在访达中显示"),
                  paths.textStorage?.attribute(.link, at: NSRange(range, in: paths.string).location, effectiveRange: nil) as? URL == actual else {
                throw UserFacingError("Smoke: original path, actual recovery path or Finder link missing")
            }
            try FileManager.default.moveItem(at: actual, to: folder.appendingPathComponent("moved.jpg"))
            _ = try FileOperations.create(in: folder, name: actual.lastPathComponent)
            let refreshed = RenameRecoveryPanel(error)
            guard descendants(refreshed.renderPreview()).compactMap({ $0 as? NSTextView }).contains(where: {
                $0.string.contains("当前位置无法确认") && !$0.string.contains("在访达中显示")
            }) else { throw UserFacingError("Smoke: recovery links an unrelated replacement") }
        }
        print("PASS: incomplete rename rollback lists the original path and verified Finder link, excludes displaced files")
        print("PASS: native file pasteboard round trip, partial move, external Finder-style copy, stale-cut invalidation; user's clipboard untouched; single-panel rename/repair renders")
    }
}
