import AppKit
import IToolsCore

enum ClipboardPersistenceSmokeChecks {
    static func run() throws {
        let domain = "itools.clipboard.persistence." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        let board = NSPasteboard.withUniqueName()
        let service = ClipboardService(defaults: defaults, pasteboard: board)
        let original = service.entries
        defer {
            service.entries = original
            service.persist(); service.flush()
            board.releaseGlobally()
            defaults.removePersistentDomain(forName: domain)
        }
        func copy(_ text: String) {
            board.clearContents()
            board.setString(text, forType: .string)
            service.record(board, source: "itools.fixture")
        }
        service.entries = []
        copy("保留收藏")
        guard let first = service.entries.first else { throw UserFacingError("Smoke: missing first clipboard record") }
        service.entries[0].pinned = true
        service.entries[0].group = "分组"
        copy("普通记录")
        copy("保留收藏")
        guard service.entries.count == 2, let repeated = service.entries.first(where: { $0.id == first.id }),
              repeated.pinned, repeated.group == "分组" else {
            throw UserFacingError("Smoke: a repeated copy lost identity, favorite or group")
        }

        // Leave ordinary saves pending until the clear and import barriers.
        service.clearIncludingQueue(retry: { _ in false })
        guard service.entries.isEmpty, Storage.load([ClipEntry].self, "clipboard.json", fallback: [first]).isEmpty else {
            throw UserFacingError("Smoke: queued snapshots survived clearing clipboard history")
        }
        let text = "新导入"
        let incoming = ClipEntry(kind: .text, text: text, source: "import", payload: [
            .init(type: "public.utf8-plain-text", data: Data(text.utf8))
        ])
        let merged = try service.mergeHistory([incoming]) { _, _ in true }
        let expected = service.entries
        service.stop(); service.flush()
        let reopened = ClipboardService(defaults: defaults, pasteboard: board)
        guard merged?.added == 1, expected == [incoming], reopened.entries == expected,
              reopened.entries.first?.fingerprint == incoming.fingerprint else {
            throw UserFacingError("Smoke: exiting after copy, clear and import restored a stale snapshot")
        }
        print("PASS: repeated copies keep identity, favorite and group. Clear, import, exit and reload retain only the import")
    }
}
