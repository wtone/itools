import AppKit
import SwiftUI
import IToolsCore

enum ClipboardScopeSmokeChecks {
    static func run(shortcuts: ShortcutManager, destination: URL) throws {
        let domain = "itools.clipboard.scope." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        let excluded = "app.excluded"
        defaults.set(excluded, forKey: "clipboard.exclusions")
        let board = NSPasteboard.withUniqueName()
        let service = ClipboardService(defaults: defaults, pasteboard: board)
        let original = service.entries
        defer {
            service.stop()
            service.entries = original
            service.persist(); service.flush()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
        }
        service.entries = []
        service.applicationActivated(excluded)
        board.clearContents()
        board.setString("A123", forType: .string)
        service.poll(source: excluded)
        let reference = Snippet(title: "编号", body: "编号 {{clipboard}}")
        let literal = Snippet(title: "回复", body: "已收到")
        guard service.entries.isEmpty, service.useSnippet(reference, paste: false, to: board, requestInput: { nil }),
              board.string(forType: .string) == "编号 A123" else {
            throw UserFacingError("Smoke: excluded app was recorded or its unmarked text was unavailable to an explicit snippet")
        }
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        let before = board.changeCount
        var prompts = 0
        func cancel() -> String? { prompts += 1; return nil }
        guard !service.useSnippet(reference, paste: true, to: board, requestInput: cancel),
              board.changeCount == before, board.string(forType: .string) == "编号 A123",
              service.useSnippet(literal, paste: false, to: board, requestInput: cancel),
              board.string(forType: .string) == "已收到", prompts == 1 else {
            throw UserFacingError("Smoke: protected snippet cancellation changed the board or literal snippet requested input")
        }
        service.snippetDraft = reference
        service.snippets = [literal]
        service.showingSnippets = true
        let content = VStack(spacing: 18) {
            ClipboardExclusions(rules: .constant(service.rules))
            ClipboardPage(service: service, shortcuts: shortcuts, showPanel: {})
        }
        try ShortcutSmokeChecks.export(content, size: NSSize(width: 680, height: 680),
                                       name: "clipboard-exclusion-scope", destination: destination)
        print("PASS: excluded text skips history, explicit snippet references unmarked text, protected cancellation and literal snippets preserve scope")
        let version = board.changeCount
        try verifyDeletion(service)
        guard board.changeCount == version else { throw UserFacingError("Smoke: history deletion changed the private pasteboard") }
        print("PASS: deleting history accounts for last sent and pending duplicates, rechecks stale prompts and preserves unrelated put-back")
    }

    private static func verifyDeletion(_ service: ClipboardService) throws {
        let a = ClipEntry(kind: .text, text: "客户 A", source: "fixture", payload: [])
        let b = ClipEntry(kind: .text, text: "客户 B", source: "fixture", payload: [])
        func send() { service.submitNext { _, finish in finish(true) } }
        var copies: ClipboardService.QueueCopies?
        service.entries = [a, b]
        service.enqueue(a); send()
        let previous = service.lastSent?.id
        service.delete(a) { copies = $0; return .cancel }
        guard previous != nil, copies?.previous == previous, copies?.pending.isEmpty == true,
              copies?.deletionDetail.contains("恢复 1 份") == true, service.entries == [a, b] else {
            throw UserFacingError("Smoke: last sent alone did not prompt for deletion")
        }
        service.delete(a) { _ in .includingQueue }
        service.putBack()
        guard service.entries == [b], service.stack.isEmpty, service.lastSent == nil else {
            throw UserFacingError("Smoke: removed previous item was still recoverable")
        }
        service.entries = [a, b]
        service.enqueue(a); service.enqueue(a); service.enqueue(b)
        let queued = service.stack.map(\.id)
        send()
        service.delete(a) { copies = $0; return .historyOnly }
        service.putBack()
        guard copies?.pending == [queued[1]], copies?.previous == queued[0],
              service.entries == [b], service.stack.map(\.id) == queued else {
            throw UserFacingError("Smoke: history-only deletion lost one of the two copies")
        }
        service.entries = [a, b]
        send()
        service.delete(a) { _ in .includingQueue }
        guard service.entries == [b], service.stack.map(\.id) == [queued[2]], service.lastSent == nil else {
            throw UserFacingError("Smoke: matching pending and recoverable items were not removed together")
        }
        service.entries = [a, b]
        service.enqueue(a); service.enqueue(a)
        send()
        service.delete(a) { copies = $0; return .includingQueue }
        service.putBack()
        guard copies?.pending.count == 2, copies?.previous == nil, service.stack.map(\.id) == [queued[2]] else {
            throw UserFacingError("Smoke: deleting customer A lost customer B's previous item")
        }
        service.enqueue(a)
        send()
        service.delete(b) { _ in send(); return .includingQueue }
        guard service.entries == [b], service.lastSent?.entry.id == a.id else {
            throw UserFacingError("Smoke: stale confirmation used after the previous item changed")
        }
    }
}
