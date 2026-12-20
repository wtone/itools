import AppKit
import Combine
import IToolsCore
import UniformTypeIdentifiers

final class ClipboardService: ObservableObject {
    struct QueuedClip: Identifiable {
        let id = UUID()
        let entry: ClipEntry
    }
    @Published var entries: [ClipEntry] = []
    @Published var snippets: [Snippet] = []
    @Published var showingSnippets = false
    @Published var snippetDraft = Snippet(title: "", body: "")
    @Published var editingSnippet: Snippet?
    private struct DeletedSnippet {
        let snippet: Snippet
        let index: Int
        let token = UUID()
    }
    @Published private var deletedSnippets: [DeletedSnippet] = []
    var undoAnchorID: UUID? {
        guard let index = deletedSnippets.last?.index, index < snippets.count else { return nil }
        return snippets[index].id
    }
    var canUndoSnippetDeletion: Bool { !deletedSnippets.isEmpty }
    @Published var enabled: Bool = false { didSet { defaults.set(enabled, forKey: "clipboard.enabled"); configure() } }
    @Published var filter = ""
    @Published var group = "全部"
    @Published var historyKind = "全部类型"
    struct Rules: Equatable {
        var maxCount: Int
        var retentionDays: Int
        var excludedApps: String
        var policy: HistoryPolicy { HistoryPolicy(maxCount: maxCount, retentionDays: retentionDays) }
        var identifiers: [String] {
            var seen = Set<String>()
            return excludedApps.split(whereSeparator: { ",，\n".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        }
        func excludes(_ source: String?) -> Bool {
            guard let source else { return !identifiers.isEmpty }
            return identifiers.contains { $0.caseInsensitiveCompare(source) == .orderedSame }
        }
    }
    private let defaults: UserDefaults
    @Published private(set) var rules: Rules
    @Published var ruleDraft: Rules
    enum SkipReason {
        case oversized, favoritesCount, favoritesBytes, quota
        var message: String {
            switch self {
            case .oversized: return "上次复制超过单项 10 MB 限制，未记录。"
            case .favoritesCount: return "收藏已占满记录条数，上次复制未记录。"
            case .favoritesBytes: return "保留收藏后剩余容量不足，上次复制未记录。"
            case .quota: return "历史空间不足，上次复制未记录。"
            }
        }
    }
    @Published private(set) var lastSkip: SkipReason?
    private var timer: Timer?
    private var expirationTimer: Timer?
    private var started = false
    private let pasteboard: NSPasteboard
    private var changeCount = 0
    private var activeSource: String?
    private var activation: AnyCancellable?
    private let saveQueue = DispatchQueue(label: "itools.clipboard.storage", qos: .utility)
    @Published private(set) var stack: [QueuedClip] = []
    @Published private(set) var lastSent: QueuedClip?
    private var progress: ClipboardQueueProgress?
    var stackCount: Int { stack.count }
    var policy: HistoryPolicy { rules.policy }
    var removalCount: Int { entries.count - ruleDraft.policy.prune(entries).count }
    var groups: [String] { ["全部", "收藏"] + Array(Set(entries.map(\.group).filter { !$0.isEmpty })).sorted() }
    var visible: [ClipEntry] { history(query: filter, kind: historyKind, group: group) }
    func history(query: String, kind: String, group: String) -> [ClipEntry] {
        let type: ClipKind? = kind == "文字" ? .text : kind == "图片" ? .image : kind == "文件" ? .files : nil
        return entries.filter { ClipboardPanelRules.matches($0, query: query, kind: type, group: group) }
    }
    init(defaults: UserDefaults = .standard, pasteboard: NSPasteboard = .general) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        let saved = Rules(maxCount: defaults.object(forKey: "clipboard.maxCount") as? Int ?? 300,
                          retentionDays: defaults.object(forKey: "clipboard.retention") as? Int ?? 30,
                          excludedApps: defaults.string(forKey: "clipboard.exclusions") ?? "com.agilebits.onepassword7,com.1password.1password,com.bitwarden.desktop,com.apple.keychainaccess")
        rules = saved
        ruleDraft = saved
        let stored = Storage.load([ClipEntry].self, "clipboard.json", fallback: [])
        entries = policy.prune(stored)
        snippets = Storage.load([Snippet].self, "snippets.json", fallback: [])
        enabled = defaults.bool(forKey: "clipboard.enabled")
        if entries.count != stored.count { persist() }
    }
    func start() { started = true; configure(); scheduleExpiration() }
    private func scheduleExpiration() {
        guard started else { return }
        expirationTimer?.invalidate()
        expirationTimer = nil
        guard rules.retentionDays > 0, let oldest = entries.last(where: { !$0.pinned }) else { return }
        let deadline = oldest.date.addingTimeInterval(Double(rules.retentionDays) * 86400 + 0.1)
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            let kept = self.policy.prune(self.entries)
            if kept.count != self.entries.count {
                self.entries = kept
                self.persist()
            } else {
                self.scheduleExpiration()
            }
        }
        expirationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func configure() {
        stopMonitoring()
        guard enabled else { return }
        activeSource = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        changeCount = pasteboard.changeCount
        activation = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.applicationActivated(app?.bundleIdentifier)
            }
        timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            guard let self, self.changeCount != self.pasteboard.changeCount else { return }
            self.poll(source: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        }
        timer?.tolerance = 0.2
    }
    private func stopMonitoring() {
        activation = nil
        timer?.invalidate(); timer = nil
    }
    func stop() {
        started = false
        expirationTimer?.invalidate(); expirationTimer = nil
        stopMonitoring(); hideQueueProgress()
    }

    func applicationActivated(_ source: String?) {
        // A copy can precede the next timer tick by several app switches. Discard
        // unclaimed changes on either side of an exclusion without reading the payload.
        if rules.excludes(activeSource) || rules.excludes(source) {
            changeCount = pasteboard.changeCount
        }
        activeSource = source
    }
    func poll(source: String?) {
        // The timer can run before the workspace notification for the same switch.
        if source != activeSource { applicationActivated(source) }
        let count = pasteboard.changeCount
        guard count != changeCount else { return }
        changeCount = count
        record(pasteboard, source: source, change: count)
    }
    private func isProtected(_ pb: NSPasteboard) -> Bool {
        let sensitive: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]
        return (pb.types ?? []).contains { sensitive.contains($0.rawValue) } ||
            (pb.pasteboardItems ?? []).contains { item in item.types.contains { sensitive.contains($0.rawValue) } }
    }
    func record(_ pb: NSPasteboard, source: String?, change: Int? = nil) {
        guard !rules.excludes(source) else { return }
        let source = source ?? "未知应用"
        let version = change ?? pb.changeCount
        guard !isProtected(pb) else { return }
        let entry: ClipEntry
        if let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty,
           let data = try? JSONEncoder().encode(files.map(\.absoluteString)) {
            entry = ClipEntry(kind: .files, text: files.map(\.lastPathComponent).joined(separator: "\n"), source: source,
                              payload: [.init(type: "com.itools.file-list", data: data)])
        } else if let type = [NSPasteboard.PasteboardType.png, .tiff].first(where: { pb.availableType(from: [$0]) != nil }), let data = pb.data(forType: type) {
            guard data.count <= 10 * 1024 * 1024 else { lastSkip = .oversized; return }
            entry = ClipEntry(kind: .image, text: "图片 · " + bytes(UInt64(data.count)), source: source, payload: [.init(type: type.rawValue, data: data)])
        } else if let text = pb.string(forType: .string), !text.isEmpty {
            let parts = [NSPasteboard.PasteboardType.string, .rtf, .html].compactMap { type -> ClipRepresentation? in
                guard let data = pb.data(forType: type) else { return nil }
                return .init(type: type.rawValue, data: data)
            }
            entry = ClipEntry(kind: .text, text: text, source: source, payload: parts)
        } else { return }
        guard pb.changeCount == version else { return }
        guard entry.byteCount <= 10 * 1024 * 1024 else { lastSkip = .oversized; return }
        let result = policy.recording(entry, in: entries)
        guard result.retained else {
            let pins = entries.filter(\.pinned)
            if pins.count >= policy.maxCount { lastSkip = .favoritesCount }
            else if pins.reduce(0, { $0 + $1.byteCount }) + entry.byteCount > policy.maxBytes { lastSkip = .favoritesBytes }
            else { lastSkip = .quota }
            return
        }
        lastSkip = nil
        entries = result.entries
        persist()
    }
    @discardableResult func copy(_ entry: ClipEntry, plain: Bool = false, paste: Bool = false, to pb: NSPasteboard = .general,
                                 queued: Bool = false) -> Bool {
        if paste && pb.name == NSPasteboard.general.name {
            return AppFocus.shared.paste(prepare: { self.copy(entry, plain: plain) })
        }
        let files = entry.fileURLs
        if entry.kind == .files {
            let hint = queued ? "未发出粘贴按键，队首和剪贴板已保留。请恢复文件后重试，或从队列移除这一组。" : "剪贴板未更改，请恢复文件后重试。"
            guard let files else {
                NoticeCenter.shared.report(UserFacingError("无法读取这组附件的文件地址。" + hint))
                return false
            }
            if let missing = files.first(where: { !FileManager.default.isReadableFile(atPath: $0.path) }) {
                NoticeCenter.shared.report(UserFacingError("找不到或无法读取「\(missing.lastPathComponent)」。" + hint))
                return false
            }
        }
        pb.clearContents()
        let success: Bool
        if plain && entry.kind == .text { success = pb.setString(entry.text, forType: .string) }
        else if let files { success = pb.writeObjects(files as [NSURL]) }
        else {
            var wrote = false
            for part in entry.payload { if pb.setData(part.data, forType: .init(part.type)) { wrote = true } }
            if entry.kind == .text, pb.string(forType: .string) == nil { wrote = pb.setString(entry.text, forType: .string) || wrote }
            success = wrote
        }
        guard success else { NoticeCenter.shared.report(UserFacingError("未能写入剪贴板，请重新复制原始内容。")); return false }
        guard pb.name == NSPasteboard.general.name else { return true }
        changeCount = pb.changeCount
        NoticeCenter.shared.success("已复制到剪贴板")
        return true
    }
    func pin(_ entry: ClipEntry, confirm: (String) -> Bool = {
        Panels.confirm("取消收藏并清除这条记录？", detail: $0, action: "取消收藏并清除")
    }) {
        var approved: (entry: ClipEntry, reason: String)?
        while let i = entries.firstIndex(where: { $0.id == entry.id }), entries[i].pinned == entry.pinned {
            var next = entries
            next[i].pinned.toggle()
            let now = Date()
            if entry.pinned && !policy.prune(next, now: now).contains(where: { $0.id == entry.id }) {
                let expired = rules.retentionDays > 0 && now.timeIntervalSince(next[i].date) > Double(rules.retentionDays) * 86400
                let reason = expired ? "这条记录已超过 \(rules.retentionDays) 天的保留期" : "这条记录超出历史条数或容量限制"
                if approved?.entry != entries[i] || approved?.reason != reason {
                    approved = (entries[i], reason)
                    let accepted = confirm(reason + "，取消收藏后将从历史中清除。如需保留内容，请先取消并复制。")
                    if started && enabled && changeCount != pasteboard.changeCount {
                        poll(source: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
                    }
                    guard accepted else { return }
                    continue
                }
                next.remove(at: i)
            }
            entries = next
            persist()
            return
        }
    }
    func assignGroup(_ entry: ClipEntry) {
        guard let value = Panels.text("分组名称（留空可移出分组）", initial: entry.group),
              let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !["全部", "收藏"].contains(name) else { NoticeCenter.shared.report(UserFacingError("这个分组名称已被系统使用。")); return }
        entries[i].group = name; persist()
    }
    enum QueueDeletion { case historyOnly, includingQueue, cancel }
    struct QueueCopies: Equatable {
        let pending: [UUID]
        let previous: UUID?
        var deletionDetail: String {
            "这条记录待发 \(pending.count) 份，可通过「放回上一项」恢复 \(previous == nil ? 0 : 1) 份。\n「只删历史」保留这些副本。「一并移除」同时删除这些副本，不清空系统剪贴板，也不撤回已粘贴的内容。"
        }
    }
    private static func confirmQueuedDeletion(_ copies: QueueCopies) -> QueueDeletion {
        let alert = NSAlert()
        alert.messageText = "删除这条剪贴板历史？"
        alert.informativeText = copies.deletionDetail
        alert.addButton(withTitle: "只删历史")
        alert.addButton(withTitle: "一并移除").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .historyOnly
        case .alertSecondButtonReturn: return .includingQueue
        default: return .cancel
        }
    }
    func delete(_ entry: ClipEntry, resolve: (QueueCopies) -> QueueDeletion = ClipboardService.confirmQueuedDeletion) {
        guard entries.contains(where: { $0.id == entry.id }) else { return }
        func copies() -> QueueCopies {
            QueueCopies(pending: stack.filter { $0.entry.id == entry.id }.map(\.id),
                        previous: lastSent?.entry.id == entry.id ? lastSent?.id : nil)
        }
        let snapshot = copies()
        if !snapshot.pending.isEmpty || snapshot.previous != nil {
            let choice = resolve(snapshot)
            guard choice != .cancel else { return }
            guard copies() == snapshot else {
                NoticeCenter.shared.success("队列已变化，请重新确认删除。")
                return
            }
            if choice == .includingQueue {
                stack.removeAll { $0.entry.id == entry.id }
                if snapshot.previous != nil { lastSent = nil }
                if progress?.isVisible == true {
                    if stack.isEmpty && lastSent == nil { hideQueueProgress() }
                    else { showQueueProgress() }
                }
            }
        }
        entries.removeAll { $0.id == entry.id }
        persist()
    }
    func clear() {
        guard Panels.confirm("清空所有剪贴板历史？", detail: "同时清空收藏、待发队列和可放回的上一项。此操作无法撤销，不会删除原始文件。", action: "清空") else { return }
        clearIncludingQueue()
    }
    func clearIncludingQueue(save: ([ClipEntry]) throws -> Void = { try Storage.save($0, "clipboard.json") },
                             retry: (String) -> Bool = { Panels.confirm("清空失败", detail: $0, action: "重试清空") }) {
        while true {
            var warning: Error?
            do { try saveQueue.sync { try save([]) } }
            catch {
                guard historyOnDiskMatches([]) else {
                    guard retry("历史、收藏、待发队列和可放回项未清空。本机仍可能保留旧记录。\n\(error.localizedDescription)") else { return }
                    continue
                }
                warning = error
            }
            entries = []; stack = []; lastSent = nil; hideQueueProgress(); scheduleExpiration()
            if let warning {
                NoticeCenter.shared.report(UserFacingError("剪贴板历史已清空，但未能确认文件权限。\n\(warning.localizedDescription)"))
            } else { NoticeCenter.shared.success("剪贴板历史、收藏和粘贴队列已清空") }
            return
        }
    }
    private func historyOnDiskMatches(_ expected: [ClipEntry]) -> Bool {
        // Storage.save can fail while setting permissions after the atomic write.
        guard let data = try? Data(contentsOf: Storage.url("clipboard.json")) else { return false }
        return (try? JSONDecoder().decode([ClipEntry].self, from: data)) == expected
    }
    func enqueue(_ entry: ClipEntry) {
        hideQueueProgress()
        stack.append(QueuedClip(entry: entry))
        NoticeCenter.shared.success("已加入连续粘贴队列")
    }
    func removeQueued(_ id: UUID) {
        hideQueueProgress()
        stack.removeAll { $0.id == id }
    }
    func moveEarlier(_ id: UUID) {
        guard let index = stack.firstIndex(where: { $0.id == id }), index > 0 else { return }
        hideQueueProgress()
        stack.swapAt(index, index - 1)
    }
    func putBack() {
        guard let item = lastSent else { return }
        stack.insert(item, at: 0)
        lastSent = nil
        if progress?.isVisible == true { showQueueProgress() }
    }
    func dismissLastSent() { lastSent = nil; hideQueueProgress() }
    func pasteNext(to target: NSRunningApplication? = nil) {
        submitNext { item, finish in
            AppFocus.shared.paste(to: target, protectQueue: true, prepare: {
                self.stack.first?.id == item.id && self.copy(item.entry, queued: true)
            }, completion: finish)
        }
    }
    func submitNext(using submit: (QueuedClip, @escaping (Bool) -> Void) -> Void) {
        guard let item = stack.first else { NoticeCenter.shared.success("连续粘贴队列为空"); return }
        submit(item) { [weak self] sent in
            guard let self, sent, self.stack.first?.id == item.id else { return }
            self.lastSent = self.stack.removeFirst()
            self.showQueueProgress()
        }
    }
    func showQueueProgress() {
        guard !stack.isEmpty || lastSent != nil else { return }
        if progress == nil { progress = ClipboardQueueProgress() }
        progress?.present(next: stack.first?.entry, count: stack.count, lastSent: lastSent?.entry.kind) { [weak self] in
            self?.putBack()
        }
    }
    func hideQueueProgress() { progress?.dismiss() }
    @discardableResult func saveSettings(confirm: (Int) -> Bool) -> Bool {
        var next = ruleDraft
        next.excludedApps = next.identifiers.joined(separator: ",")
        let snapshot = entries
        let kept = next.policy.prune(snapshot)
        let count = snapshot.count - kept.count
        if count > 0 {
            guard confirm(count) else { return false }
            guard entries == snapshot else {
                NoticeCenter.shared.success("记录已更新，请核对清理数量后重新保存")
                return false
            }
            do { try saveQueue.sync { try Storage.save(kept, "clipboard.json") } }
            catch { NoticeCenter.shared.report(error); return false }
            entries = kept
        }
        defaults.set(next.maxCount, forKey: "clipboard.maxCount")
        defaults.set(next.retentionDays, forKey: "clipboard.retention")
        defaults.set(next.excludedApps, forKey: "clipboard.exclusions")
        if next.excludedApps != rules.excludedApps { changeCount = pasteboard.changeCount }
        rules = next
        ruleDraft = next
        scheduleExpiration()
        NoticeCenter.shared.success(count == 0 ? "剪贴板规则已保存" : "规则已保存，已清理 \(count) 条记录")
        return true
    }
    func persist() {
        scheduleExpiration()
        let snapshot = entries
        saveQueue.async { do { try Storage.save(snapshot, "clipboard.json") } catch { NoticeCenter.shared.report(error) } }
    }
    func flush() { saveQueue.sync {} }
    @discardableResult func saveSnippet(title: String, body: String, group: String, replacing id: UUID? = nil) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        var item = Snippet(title: title, body: body, group: group.isEmpty ? "未分组" : group)
        var next = snippets
        if let id {
            guard let index = next.firstIndex(where: { $0.id == id }) else { return false }
            item.id = id
            next[index] = item
        } else { next.append(item) }
        guard storeSnippets(next) else { return false }
        NoticeCenter.shared.success("快捷短语已保存")
        return true
    }
    func removeSnippet(_ id: UUID) {
        guard let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        var next = snippets
        let deleted = DeletedSnippet(snippet: next.remove(at: index), index: index)
        guard storeSnippets(next) else { return }
        deletedSnippets.append(deleted)
        let token = deleted.token
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.deletedSnippets.removeAll { $0.token == token }
        }
    }
    func undoSnippetDeletion() {
        guard let deleted = deletedSnippets.last else { return }
        var next = snippets
        next.insert(deleted.snippet, at: min(deleted.index, next.count))
        if storeSnippets(next) { deletedSnippets.removeLast() }
    }
    private func storeSnippets(_ next: [Snippet]) -> Bool {
        do { try Storage.save(next, "snippets.json"); snippets = next; return true }
        catch { NoticeCenter.shared.report(error); return false }
    }
    final class SnippetSession {
        fileprivate var copied: (id: UUID, body: String, board: NSPasteboard.Name, version: Int)?
    }
    @discardableResult func useSnippet(_ snippet: Snippet, paste: Bool, to board: NSPasteboard = .general,
                                      target: NSRunningApplication? = nil, session: SnippetSession? = nil,
                                      requestInput: () -> String? = {
        NSApp.activate(ignoringOtherApps: true)
        return Panels.text("剪贴板内容受保护，请手动填写替换文字。取消将保留原剪贴板。")
    }) -> Bool {
        var value = ""
        if snippet.body.contains("{{clipboard}}") {
            let version = board.changeCount
            if isProtected(board) {
                guard let manual = requestInput(), !manual.isEmpty else { return false }
                value = manual
            } else if paste, let copy = session?.copied, copy.id == snippet.id, copy.body == snippet.body,
                      copy.board == board.name, copy.version == version {
                let unchanged = { board.changeCount == version && !self.isProtected(board) }
                return board.name == NSPasteboard.general.name ? AppFocus.shared.paste(to: target, prepare: unchanged) : unchanged()
            } else {
                value = board.string(forType: .string) ?? ""
            }
            guard board.changeCount == version else {
                NoticeCenter.shared.success("剪贴板已更新，已取消本次短语操作。")
                return false
            }
        }
        let expanded = snippet.expanded(clipboard: value)
        let prepare = {
            board.clearContents()
            guard board.setString(expanded, forType: .string) else { NoticeCenter.shared.report(UserFacingError("未能复制短语，请重试。")); return false }
            if board.name == NSPasteboard.general.name { self.changeCount = board.changeCount }
            return true
        }
        if paste && board.name == NSPasteboard.general.name { return AppFocus.shared.paste(to: target, prepare: prepare) }
        guard prepare() else { return false }
        if !paste { session?.copied = (snippet.id, snippet.body, board.name, board.changeCount) }
        NoticeCenter.shared.success("已复制短语")
        return true
    }
    func exportHistory(_ snapshot: [ClipEntry]) {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "iTools-剪贴板.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.message = "本次导出已选定的 \(snapshot.count) 条记录，包含原始数据和文件完整路径，未加密。请使用新文件名，不会覆盖同名文件。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            do {
                let backup = try await Task.detached { try ClipboardBackup(snapshot, destination: url) }.value
                let count = backup.files.count
                if count > 1 {
                    let names = backup.files.map(\.lastPathComponent).joined(separator: "\n")
                    guard Panels.confirm("这份备份需要分为 \(count) 卷",
                        detail: "每卷最多 5000 条、150 MiB。恢复时请按编号依次导入。\n\(names)", action: "分卷导出") else { return }
                }
                let job = Task.detached { try backup.write() }
                let progress = NSAlert()
                if count > 1, let window {
                    progress.messageText = "正在导出 \(count) 卷剪贴板备份…"
                    progress.informativeText = "取消会保留已经写完的分卷。"
                    progress.addButton(withTitle: "取消导出")
                    progress.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { job.cancel() } }
                }
                defer { progress.window.sheetParent?.endSheet(progress.window, returnCode: .stop) }
                try await job.value
                NoticeCenter.shared.success("已导出 \(snapshot.count) 条记录，共 \(count) 卷。")
            } catch { NoticeCenter.shared.report(error) }
        }
    }
    func importHistory() {
        guard let url = Panels.chooseFiles(types: ["json"], multiple: false).first else { return }
        NoticeCenter.shared.perform {
            let imported = try ClipboardBackup.read(url)
            let result = try mergeHistory(imported) { preview, changed in
                let title = "导入将移除本机 \(preview.removed) 条记录，继续吗？"
                let warning = changed ? "记录或规则已变化，已重新计算。请再次核对。\n" : ""
                return Panels.confirm(title, detail: warning + Self.importSummary(preview) + "\n移除后无法撤销。",
                                      action: "继续导入")
            }
            if let result {
                NoticeCenter.shared.success("导入结果　" + Self.importSummary(result) + "本机移除 \(result.removed) 条。")
            }
        }
    }
    private static func importSummary(_ result: HistoryMerge) -> String {
        var summary = "备份新增 \(result.added) 条，更新 \(result.updated) 条，未保留 \(result.notRetained) 条"
        if result.notRetained > 0 { summary += "（重复、过期或超限）" }
        if result.skipped > 0 { summary += "，另跳过 \(result.skipped) 条无效或标识冲突的记录" }
        return summary + "。"
    }
    func mergeHistory(_ imported: [ClipEntry],
                      save: ([ClipEntry]) throws -> Void = { try Storage.save($0, "clipboard.json") },
                      confirm: (HistoryMerge, Bool) -> Bool) throws -> HistoryMerge? {
        var result = policy.merging(imported, into: entries)
        var changed = false
        while result.removed > 0 {
            let snapshot = entries, previousRules = rules
            let accepted = confirm(result, changed)
            // A modal alert can delay the normal pasteboard polling timer.
            if started && enabled && changeCount != pasteboard.changeCount {
                poll(source: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            }
            guard accepted else { return nil }
            let current = policy.merging(imported, into: entries)
            if entries == snapshot && rules == previousRules && current == result { break }
            result = current
            changed = true
        }
        guard result.entries != entries else { return result }
        do { try saveQueue.sync { try save(result.entries) } }
        catch {
            guard historyOnDiskMatches(result.entries) else { throw error }
            entries = result.entries
            scheduleExpiration()
            throw UserFacingError("导入已写入，但后续操作失败。\(error.localizedDescription)")
        }
        entries = result.entries
        scheduleExpiration()
        return result
    }
}
