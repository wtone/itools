import AppKit
import IToolsCore

enum ClipboardSafetySmokeChecks {
    static func run() throws {
        let domain = "iTools.clipboard.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        let pb = NSPasteboard.withUniqueName()
        let service = ClipboardService(defaults: defaults, pasteboard: pb)
        let original = service.entries
        defer {
            service.entries = original
            service.persist()
            service.flush()
            defaults.removePersistentDomain(forName: domain)
            pb.releaseGlobally()
        }
        func require(_ value: Bool, _ message: String) throws {
            if !value { throw UserFacingError("Smoke: " + message) }
        }
        func record(_ text: String, source: String = "itools.fixture") {
            pb.clearContents()
            pb.setString(text, forType: .string)
            service.record(pb, source: source)
        }
        service.entries = (0..<150).map { n in
            ClipEntry(kind: .text, text: "sample \(n)", source: "test", payload: [.init(type: "text", data: Data("\(n)".utf8))])
        }
        service.entries[0].pinned = true
        let pin = service.entries[0].id
        service.ruleDraft.maxCount = 100
        service.ruleDraft.excludedApps = "app.Excluded, app.excluded"
        try require(service.removalCount == 50, "wrong initial preview")
        record("before saving", source: "app.excluded")
        try require(service.entries.count == 151 && service.removalCount == 51, "draft changed live recording")
        var requested = 0
        let cancelled = service.saveSettings { requested = $0; return false }
        try require(!cancelled && requested == 51 && service.entries.count == 151 && service.rules.maxCount == 300, "cancelled pruning")
        let stale = service.saveSettings { _ in record("during confirmation"); return true }
        try require(!stale && service.entries.count == 152 && service.rules.maxCount == 300, "stale destructive confirmation")
        let saved = service.saveSettings { $0 == 52 }
        let restarted = ClipboardService(defaults: defaults)
        try require(saved && restarted.rules.maxCount == 100 && restarted.entries.count == 100 &&
                    restarted.entries.contains { $0.id == pin && $0.pinned }, "saved policy or pins lost on restart")
        let ids = restarted.entries.map(\.id)
        restarted.record(pb, source: "APP.EXCLUDED")
        try require(restarted.entries.map(\.id) == ids && restarted.rules.identifiers.count == 1, "application exclusion")
        restarted.flush()
        print("PASS: isolated clipboard draft, changing removal count, cancel, stale confirmation, saved exclusions, restart and pins")

        let allowed = "app.allowed", excluded = "APP.EXCLUDED"
        func write(_ value: String) {
            pb.clearContents()
            pb.setString(value, forType: .string)
        }
        service.applicationActivated(allowed)
        service.applicationActivated(excluded)
        write("excluded between two polls")
        service.applicationActivated(allowed)
        service.poll(source: allowed)
        service.applicationActivated(excluded)
        write("timer before activation notification")
        service.poll(source: allowed)
        write("uncertain source")
        service.applicationActivated(nil)
        service.poll(source: allowed)
        service.flush()
        try require(service.entries.map(\.id) == ids && Storage.load([ClipEntry].self, "clipboard.json", fallback: []).map(\.id) == ids,
                    "an excluded or ambiguous change crossed an app switch")
        write("ordinary follow-up")
        service.poll(source: allowed)
        try require(service.entries.first?.text == "ordinary follow-up" && service.entries.first?.source == allowed,
                    "activation guard blocked the next ordinary copy")
        print("PASS: excluded app switches, timer before notification, unknown source, disk contents and next permitted copy")

        service.entries = service.entries.map { var pin = $0; pin.pinned = true; return pin }
        record("cannot fit")
        try require(service.lastSkip == .favoritesCount && service.entries.count == 100, "full favorites not reported")
        pb.clearContents()
        pb.setData(Data(count: 10 * 1024 * 1024 + 1), forType: .png)
        service.record(pb, source: "APP.EXCLUDED")
        try require(service.lastSkip == .favoritesCount, "excluded app changed feedback")
        service.record(pb, source: "test")
        try require(service.lastSkip == .oversized, "oversized image not reported")
        service.entries.removeLast()
        record("fits now")
        try require(service.lastSkip == nil && service.entries.first?.text == "fits now", "recording did not recover")
        pb.clearContents()
        pb.setString("hidden", forType: .string)
        pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        service.record(pb, source: "test")
        try require(service.lastSkip == nil && service.entries.first?.text == "fits now", "sensitive content was recorded")
        print("PASS: full favorites and oversized items show reasons; exclusion stays silent and the next accepted item clears feedback")
        let originalSnippets = service.snippets
        defer { try? Storage.save(originalSnippets, "snippets.json") }
        service.snippets = ["A", "B", "C"].map { Snippet(title: $0, body: "content", group: "常用") }
        let order = service.snippets.map(\.id)
        let template = "已收到 {{clipboard}}"
        try require(service.saveSnippet(title: "B2", body: template, group: "常用", replacing: order[1]), "editing failed")
        try require(!service.saveSnippet(title: " ", body: "x", group: "常用", replacing: order[1]), "empty title accepted")
        service.removeSnippet(order[1])
        try require(service.snippets.count == 2 && service.canUndoSnippetDeletion, "deletion not reversible")
        service.undoSnippetDeletion()
        let restored = ClipboardService(defaults: defaults).snippets
        try require(restored.map(\.id) == order && restored[1].title == "B2" && restored[1].group == "常用" &&
                    restored[1].body == template, "snippet order, identity or template was lost")
        pb.clearContents()
        pb.setString("测试", forType: .string)
        try require(service.useSnippet(restored[1], paste: false, to: pb) && pb.string(forType: .string) == "已收到 测试",
                    "template expansion with current pasteboard")
        print("PASS: edit and undo deletion keep snippet identity, order, group and unexpanded template across reload")

        for mark in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"] {
            let first = NSPasteboardItem(), second = NSPasteboardItem()
            first.setString("first", forType: .string)
            second.setString("protected", forType: .string)
            second.setData(Data(), forType: .init(mark))
            pb.clearContents()
            try require(pb.writeObjects([first, second]), "mixed board fixture")
            let stamp = pb.changeCount
            let copied = service.useSnippet(restored[1], paste: false, to: pb, requestInput: { nil })
            try require(!copied && pb.changeCount == stamp, "protected text was expanded or board was modified")
        }
        try require(service.useSnippet(restored[1], paste: false, to: pb, requestInput: { "手填" }) &&
                    pb.string(forType: .string) == "已收到 手填", "manual template substitution")
        pb.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        var requestedInput = false
        let copied = service.useSnippet(restored[0], paste: false, to: pb) { requestedInput = true; return nil }
        try require(copied && !requestedInput && pb.string(forType: .string) == "content", "literal snippet read clipboard")
        print("PASS: protected mixed clipboard items, cancel without writes, manual substitution and literal snippets")

        let rtf = Data(#"{\rtf1 hello}"#.utf8)
        let rich = ClipEntry(kind: .text, text: "hello", source: "test", payload: [
            .init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data("hello".utf8)),
            .init(type: NSPasteboard.PasteboardType.rtf.rawValue, data: rtf)
        ])
        var mismatch = rich
        mismatch.text = "false preview"
        let merged = service.policy.merging([mismatch, rich], into: [])
        try require(merged.skipped == 1 && merged.entries == [rich] && service.copy(merged.entries[0], to: pb) &&
                    pb.string(forType: .string) == "hello" && pb.data(forType: .rtf) == rtf, "import and rich copy")
        print("PASS: inconsistent backup text skipped and rich content retained on copy")

        service.flush()
        var savedPin = rich
        savedPin.date = Date().addingTimeInterval(-31 * 86400)
        savedPin.pinned = true
        let expired = ClipEntry(kind: .text, text: "expired", source: "test", payload: [], date: savedPin.date)
        try Storage.save([savedPin, expired], "clipboard.json")
        let cleaning = ClipboardService(defaults: defaults, pasteboard: pb)
        cleaning.flush()
        try require(!cleaning.enabled && Storage.load([ClipEntry].self, "clipboard.json", fallback: []) == [savedPin],
                    "startup did not write pruned history with recording disabled")
        cleaning.entries.insert(ClipEntry(kind: .text, text: "expiring", source: "test", payload: [],
                                         date: Date().addingTimeInterval(-30 * 86400 + 0.2)), at: 0)
        cleaning.persist()
        cleaning.start()
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        cleaning.stop()
        cleaning.flush()
        try require(cleaning.entries == [savedPin] && Storage.load([ClipEntry].self, "clipboard.json", fallback: []) == [savedPin] &&
                    ClipboardService(defaults: defaults, pasteboard: pb).entries == [savedPin], "idle expiration or restart lost pins")
        print("PASS: expired history removed on disk at startup and during idle with recording off, pins survive restart")
    }
}
