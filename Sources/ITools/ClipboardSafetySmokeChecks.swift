import AppKit
import IToolsCore

enum ClipboardSafetySmokeChecks {
    private static func checkUnpin(_ service: ClipboardService) throws {
        let rules = service.rules
        var old = ClipEntry(kind: .text, text: "old", source: "test", payload: [], date: Date().addingTimeInterval(-60 * 86400))
        var fresh = ClipEntry(kind: .text, text: "fresh", source: "test", payload: [], date: Date().addingTimeInterval(-86400))
        old.pinned = true; fresh.pinned = true
        service.entries = [fresh, old]
        service.persist(); service.flush()
        var prompts = [String]()
        service.pin(old) { prompts.append($0); return false }
        service.flush()
        guard prompts.count == 1, prompts[0].contains("30 天"), service.entries == [fresh, old],
              Storage.load([ClipEntry].self, "clipboard.json", fallback: []) == [fresh, old] else {
            throw UserFacingError("Smoke: cancelling unpin did not preserve the expired favorite")
        }
        service.pin(old) { prompts.append($0); return true }
        service.pin(fresh) { prompts.append($0); return false }
        fresh.pinned = false
        service.flush()
        guard prompts.count == 2, service.entries == [fresh],
              Storage.load([ClipEntry].self, "clipboard.json", fallback: []) == [fresh] else {
            throw UserFacingError("Smoke: confirmed unpin or one-click recent unpin failed")
        }
        service.entries = [old]
        service.pin(old) { _ in
            service.entries[0].date = Date()
            return true
        }
        guard service.entries.first?.id == old.id, service.entries.first?.pinned == false else {
            throw UserFacingError("Smoke: stale unpin confirmation deleted a refreshed record")
        }
        service.ruleDraft.retentionDays = 0
        service.ruleDraft.maxCount = 1
        service.saveSettings { _ in false }
        fresh.pinned = true
        service.entries = [fresh, old]
        service.pin(old) { prompts.append($0); return false }
        guard prompts.count == 3, prompts.last?.contains("容量限制") == true, service.entries == [fresh, old] else {
            throw UserFacingError("Smoke: unpin ignored the quota with unlimited retention")
        }
        service.entries = [old]
        service.pin(old) { prompts.append($0); return false }
        guard prompts.count == 3, service.entries.first?.pinned == false else {
            throw UserFacingError("Smoke: unlimited retention unnecessarily blocked unpin")
        }
        service.entries = []
        service.ruleDraft = rules
        service.saveSettings { _ in false }
        print("PASS: unpin previews expiration and quota loss, preserves cancellation and refreshed records, skips safe prompts")
    }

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
        try checkUnpin(service)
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

        let now = Date()
        func item(_ age: Int) -> ClipEntry {
            let text = "backup \(age)"
            return ClipEntry(kind: .text, text: text, source: "test",
                             payload: [.init(type: "public.utf8-plain-text", data: Data(text.utf8))],
                             date: now.addingTimeInterval(-Double(age)))
        }
        func reloaded() -> [ClipEntry] { ClipboardService(defaults: defaults, pasteboard: pb).entries }
        var a = item(1), b = item(2), c = item(3)
        a.group = "客户 A"; b.group = "客户 B"; c.group = "客户 A"
        service.entries = [a, b]; service.group = a.group
        let choices = service.exportChoices(visible: service.visible)
        service.entries.insert(c, at: 0)
        let exported = try JSONDecoder().decode([ClipEntry].self, from: JSONEncoder().encode(choices[0].records))
        try require(choices.count == 2 && exported == [a] && choices[1].records == [a, b], "export scope changed after copy")
        service.group = "全部"
        let all = service.exportChoices(visible: service.visible)
        try require(all.count == 1 && all[0].records == [c, a, b], "unfiltered backup did not include every entry")
        print("PASS: filtered JSON includes only customer A at selection time, full backup includes later copies")
        let local = (11...110).map(item), incoming = (1...10).map(item)
        service.entries = local
        service.persist()
        service.flush()
        var removed = 0
        let cancelledImport = try service.mergeHistory(incoming) { preview, _ in
            removed = preview.removed
            return false
        }
        try require(cancelledImport == nil && removed == 10 && service.entries == local && reloaded() == local,
                    "cancelled import changed existing history")
        service.ruleDraft.excludedApps = ""
        try require(service.saveSettings { _ in false }, "fixture exclusions")
        service.start()
        service.enabled = true
        var previews = [Set<UUID>]()
        var revised = false
        let staleImport = try service.mergeHistory(incoming) { preview, changed in
            previews.append(Set(service.entries.map(\.id)).subtracting(preview.entries.map(\.id)))
            if previews.count == 1 { write("while reviewing import"); return true }
            revised = changed
            return false
        }
        service.enabled = false
        service.stop()
        service.flush()
        let afterCopy = service.entries
        try require(staleImport == nil && revised &&
                    previews == [Set(local.suffix(10).map(\.id)), Set(local.dropLast().suffix(10).map(\.id))] &&
                    afterCopy.first?.text == "while reviewing import" && afterCopy.dropFirst() == local.dropLast() &&
                    reloaded() == afterCopy, "stale import lost a copy or reused a confirmation for different records")
        service.start()
        service.enabled = true
        let cancelledDuringCopy = try service.mergeHistory(incoming) { _, _ in
            write("copy then cancel")
            return false
        }
        service.stop()
        service.flush()
        let beforeFailure = service.entries
        try require(cancelledDuringCopy == nil && beforeFailure.first?.text == "copy then cancel" &&
                    beforeFailure.dropFirst() == afterCopy.dropLast() && reloaded() == beforeFailure,
                    "immediate cancellation dropped an ordinary copy or wrote imported entries")
        service.enabled = false
        print("PASS: a copy during the first import alert survives immediate cancellation, stop and reload")
        enum WriteFailure: Error { case simulated }
        do {
            _ = try service.mergeHistory(incoming, save: { _ in throw WriteFailure.simulated }) { _, _ in true }
            throw UserFacingError("Smoke: failed import reported success")
        } catch WriteFailure.simulated {}
        try require(service.entries == beforeFailure && reloaded() == beforeFailure, "failed import changed history")
        let accepted = try service.mergeHistory(incoming) { preview, _ in preview.added == 10 && preview.removed == 10 }
        try require(accepted?.entries == service.entries && service.entries == reloaded() && service.entries.count == 100,
                    "confirmed import did not survive restart")
        let again = try service.mergeHistory(incoming) { _, _ in false }
        try require(again?.notRetained == 10 && again?.added == 0, "no-op import requested confirmation or reported new records")
        let extra = item(0)
        do {
            _ = try service.mergeHistory([extra], save: {
                try Storage.save($0, "clipboard.json")
                throw WriteFailure.simulated
            }) { _, _ in true }
            throw WriteFailure.simulated
        } catch let error as UserFacingError {
            try require(error.message.contains("已写入") && service.entries.contains(extra) && reloaded() == service.entries,
                        "post-write failure left stale history")
        }
        print("PASS: import preview, cancel, changed evictions after a copy, failed write, confirmation, restart and repeat")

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

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let content = Data("clipboard original".utf8)
        try content.write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        pb.clearContents()
        try require(pb.writeObjects([file as NSURL]), "file clipboard fixture")
        cleaning.record(pb, source: "test")
        let beforeClear = cleaning.entries
        try require(beforeClear.count == 2 && beforeClear[0].kind == .files && beforeClear[1] == savedPin, "clear fixture")
        cleaning.enqueue(savedPin)
        cleaning.enqueue(beforeClear[0])
        cleaning.submitNext { _, finish in finish(true) }
        let queued = cleaning.stack.map(\.id), sent = cleaning.lastSent?.id
        var prompt = ""
        cleaning.clearIncludingQueue(save: { _ in throw WriteFailure.simulated }, retry: { prompt = $0; return false })
        try require(prompt.contains("未清空") && prompt.contains("本机") && cleaning.entries == beforeClear &&
                    reloaded() == beforeClear && queued.count == 1 && cleaning.stack.map(\.id) == queued &&
                    sent != nil && cleaning.lastSent?.id == sent, "failed clear hid old records or lost queue state")
        var attempts = 0
        cleaning.clearIncludingQueue(save: { entries in
            attempts += 1
            if attempts == 1 { throw WriteFailure.simulated }
            try Storage.save(entries, "clipboard.json")
        }, retry: { _ in attempts == 1 })
        cleaning.putBack()
        let reopened = ClipboardService(defaults: defaults, pasteboard: pb)
        let originalData = try Data(contentsOf: file)
        try require(attempts == 2 && cleaning.entries.isEmpty && cleaning.stack.isEmpty && cleaning.lastSent == nil &&
                    reopened.entries.isEmpty && reopened.stack.isEmpty && reopened.lastSent == nil &&
                    originalData == content, "retry left history or queue items or modified the original file")

        cleaning.entries = [savedPin]
        cleaning.persist()
        cleaning.enqueue(savedPin)
        let previousPresenter = NoticeCenter.shared.errorPresenter
        defer { NoticeCenter.shared.errorPresenter = previousPresenter }
        var warning = ""
        NoticeCenter.shared.errorPresenter = { warning = $0 }
        cleaning.clearIncludingQueue(save: {
            try Storage.save($0, "clipboard.json")
            throw WriteFailure.simulated
        }, retry: { _ in false })
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try require(warning.contains("已清空") && warning.contains("权限") && cleaning.entries.isEmpty &&
                    cleaning.stack.isEmpty && reloaded().isEmpty, "post-write failure did not report the actual clear result")
        print("PASS: failed clear preserves history, pins, queue and put-back item. Retry survives restart, keeps originals and distinguishes permission failures")
    }
}
