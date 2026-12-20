import AppKit
import IToolsCore

enum SnippetSessionSmokeChecks {
    static func run() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let service = ClipboardService(pasteboard: board)
        let state = ClipboardPanelState(service: service)
        state.reset(snippets: true)
        let order = Snippet(title: "订单号", body: "订单 {{clipboard}}")
        func set(_ text: String) {
            board.clearContents()
            board.setString(text, forType: .string)
        }
        func use(_ snippet: Snippet, paste: Bool, manual: String? = nil) -> Bool {
            service.useSnippet(snippet, paste: paste, to: board, session: state.snippetSession) { manual }
        }
        set("A123")
        guard use(order, paste: true), board.string(forType: .string) == "订单 A123" else {
            throw UserFacingError("Smoke: direct snippet paste did not expand once")
        }
        set("A123")
        guard use(order, paste: false), board.string(forType: .string) == "订单 A123" else {
            throw UserFacingError("Smoke: single-click snippet copy failed")
        }
        let copied = board.changeCount
        guard use(order, paste: true), board.changeCount == copied, board.string(forType: .string) == "订单 A123" else {
            throw UserFacingError("Smoke: pasting a previously copied snippet re-expanded or rewrote it")
        }
        set("B456")
        guard use(order, paste: true), board.string(forType: .string) == "订单 B456" else {
            throw UserFacingError("Smoke: snippet paste ignored newer clipboard content")
        }
        set("A123")
        var edited = order
        edited.body = "请确认 {{clipboard}}"
        guard use(order, paste: false), use(edited, paste: true), board.string(forType: .string) == "请确认 订单 A123" else {
            throw UserFacingError("Smoke: revised snippet unexpectedly reused a prior copy")
        }
        set("B456")
        guard use(order, paste: false) else { throw UserFacingError("Smoke: missing copy before protected input") }
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        let protected = board.changeCount
        guard !use(order, paste: true), board.changeCount == protected,
              use(order, paste: true, manual: "手填"), board.string(forType: .string) == "订单 手填" else {
            throw UserFacingError("Smoke: prior copy bypassed protected input or changed it on cancel")
        }
        let literal = Snippet(title: "回复", body: "已收到")
        guard use(literal, paste: false), use(literal, paste: true), board.string(forType: .string) == "已收到" else {
            throw UserFacingError("Smoke: literal snippet changed")
        }
        let previous = state.snippetSession
        state.reset(snippets: true)
        guard state.snippetSession !== previous else { throw UserFacingError("Smoke: reopening retained the previous snippet session") }
        print("PASS: direct and delayed snippet paste expand once, new contents and edits refresh, protected input and literal snippets preserved")
    }
}
