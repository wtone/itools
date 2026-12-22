import AppKit
import SwiftUI
import IToolsCore

enum ClipboardNavigationSmokeChecks {
    static func run() throws {
        let model = AppModel(), service = model.clipboard
        let controller = ClipboardPanelController(model: model)
        defer { controller.close() }
        let client = ClipEntry(kind: .text, text: "模拟客户甲", source: "Fixture", payload: [])
        let picture = ClipEntry(kind: .image, text: "模拟客户乙", source: "Fixture", payload: [])
        service.entries = [client, picture]
        service.snippets = []
        service.showingSnippets = false
        model.selectPage(.recording, onHover: true)
        model.selectPage(.clipboard, onHover: true)
        guard model.page == .clipboard, model.clipboardHistoryHidden else {
            throw UserFacingError("Smoke: hovering clipboard left the recording page visible or exposed history")
        }
        model.selectPage(.clipboard)
        guard !model.clipboardHistoryHidden else { throw UserFacingError("Smoke: sidebar click did not reveal history") }
        model.selectPage(.settings, onHover: true)
        guard model.page == .settings else { throw UserFacingError("Smoke: ordinary sidebar hover disabled") }
        model.selectPage(.clipboard, onHover: true)
        guard model.clipboardHistoryHidden else { throw UserFacingError("Smoke: returning hover exposed history") }
        model.performCommand(ToolPage.clipboard.shortcutID)
        guard model.page == .clipboard, !model.clipboardHistoryHidden else {
            throw UserFacingError("Smoke: clipboard shortcut did not reveal history")
        }
        model.selectPage(.recording, onHover: true)
        service.showingSnippets = true
        model.selectPage(.clipboard, onHover: true)
        guard model.page == .clipboard, !model.clipboardHistoryHidden, service.showingSnippets else {
            throw UserFacingError("Smoke: sidebar hover blocked the snippets tab")
        }
        service.snippetDraft.body = "回复草稿"
        service.filter = "模拟客户"
        var visits = [Bool]()
        model.showWindow = { [weak service] in if let service { visits.append(service.showingSnippets) } }
        for layout in ClipboardLayout.allCases {
            model.clipboardPanel.layout = layout
            for snippets in [true, false] {
                service.showingSnippets = !snippets
                controller.state.reset(snippets: snippets)
                let binding = Binding(get: { controller.state.snippets }, set: { controller.state.snippets = $0 })
                let tabs = HoverTabs.clipboard("剪贴板", snippets: binding)
                guard tabs.allowsHover() != snippets,
                      snippets ? controller.state.items.isEmpty : controller.state.items.map(\.id) == [client.id, picture.id] else {
                    throw UserFacingError("Smoke: hover would reveal clipboard clients or block deliberate shortcuts")
                }
                let count = visits.count
                controller.content().manage()
                guard model.page == .clipboard, visits.count == count + 1, visits.last == snippets,
                      service.snippetDraft.body == "回复草稿", service.filter == "模拟客户" else {
                    throw UserFacingError("Smoke: wrong management tab or lost draft/filter")
                }
            }
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = "itools.smoke.manage." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw UserFacingError("Smoke: no test defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = Storage.load([Snippet].self, "snippets.json", fallback: [])
        defer { try? Storage.save(original, "snippets.json") }
        let disabled = ClipboardService(defaults: defaults, pasteboard: board)
        disabled.snippets = []
        guard !disabled.enabled, disabled.saveSnippet(title: "接单", body: "收到", group: "服务"),
              let first = disabled.snippets.first else { throw UserFacingError("Smoke: first snippet unavailable") }
        let state = ClipboardPanelState(service: disabled)
        state.reset(snippets: true)
        guard state.selected?.id == first.id, disabled.useSnippet(first, paste: false, to: board),
              board.string(forType: .string) == "收到", !disabled.enabled else {
            throw UserFacingError("Smoke: snippets required enabling history")
        }
        print("PASS: sidebar and snippet hover keep synthetic client history hidden, both layouts open the right management tab in one action and preserve drafts; first snippet works with history off")
    }
}
