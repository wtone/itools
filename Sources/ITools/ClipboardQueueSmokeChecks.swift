import AppKit
import SwiftUI
import IToolsCore

enum ClipboardQueueSmokeChecks {
    private static func checkAttachments() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        let board = NSPasteboard.withUniqueName(), service = ClipboardService(pasteboard: board)
        let presenter = NoticeCenter.shared.errorPresenter
        defer {
            NoticeCenter.shared.errorPresenter = presenter
            service.stop()
            board.releaseGlobally()
            try? manager.removeItem(at: root)
        }
        let a = try FileOperations.create(in: root, name: "附件 A.txt")
        let b = try FileOperations.create(in: root, name: "附件 B.txt")
        let moved = root.appendingPathComponent("已改名.txt")
        let paths = try JSONEncoder().encode([a.absoluteString, b.absoluteString])
        let group = ClipEntry(kind: .files, text: "附件 A.txt\n附件 B.txt", source: "fixture",
                              payload: [.init(type: "com.itools.file-list", data: paths)])
        service.enqueue(group)
        service.enqueue(ClipEntry(kind: .text, text: "C", source: "fixture", payload: []))
        let ids = service.stack.map(\.id)
        board.clearContents()
        board.setString("原剪贴板", forType: .string)
        let before = board.changeCount
        var warning: String?, sent = 0
        NoticeCenter.shared.errorPresenter = { warning = $0 }
        func attempt() {
            service.submitNext { item, finish in
                let prepared = service.copy(item.entry, to: board, queued: true)
                if prepared { sent += 1 }
                finish(prepared)
            }
        }
        try manager.moveItem(at: b, to: moved)
        attempt()
        let deadline = Date().addingTimeInterval(2)
        while warning == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard warning?.contains(b.lastPathComponent) == true, sent == 0, board.changeCount == before,
              board.string(forType: .string) == "原剪贴板", service.stack.map(\.id) == ids, service.lastSent == nil else {
            throw UserFacingError("Clipboard queue smoke: missing attachment replaced the clipboard, submitted a partial group or consumed an item")
        }
        try manager.moveItem(at: moved, to: b)
        attempt()
        let written = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        guard written == [a, b], sent == 1, service.stack.map(\.id) == [ids[1]], service.lastSent?.id == ids[0] else {
            throw UserFacingError("Clipboard queue smoke: restored attachment did not advance exactly once with both URLs")
        }
        print("PASS: renamed attachment preserves private clipboard and both queue items; retry submits both files and advances once")
    }

    static func run(model: AppModel, destination: URL) throws {
        try checkAttachments()
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw UserFacingError("Clipboard queue smoke: " + message) }
        }
        let service = model.clipboard
        try require(service.stack.isEmpty && service.lastSent == nil, "expected isolated queue")
        let originalEntries = service.entries, originalLayout = model.clipboardPanel.layout
        let live = ProcessInfo.processInfo.arguments.contains("--scroll-fixture-check")
        let fixtures = NSRunningApplication.runningApplications(withBundleIdentifier: "app.itools.scrollfixturedebug")
        let target = live && fixtures.count == 1 ? fixtures.first : nil
        try require(!live || (target != nil && CGPreflightPostEventAccess()), "private input fixture or event permission unavailable")
        let board = target.map { NSPasteboard(name: .init("app.itools.fixture.\($0.processIdentifier)")) } ?? .withUniqueName()
        let count = NSPasteboard.general.changeCount
        let controller = ClipboardPanelController(model: model)
        defer {
            controller.close()
            service.stack.map(\.id).forEach(service.removeQueued)
            service.dismissLastSent()
            service.entries = originalEntries
            service.persist()
            service.flush()
            model.clipboardPanel.layout = originalLayout
            board.releaseGlobally()
        }
        let fields = ["林小满", "青岚路 18 号", "138 •••• 9860"]
        service.entries = fields.map { ClipEntry(kind: .text, text: $0, source: "iTools", payload: []) }
        model.clipboardPanel.layout = .horizontal
        controller.toggle()
        try require(controller.panel.isVisible, "panel missing")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(controller.panel.contentView?.layer?.animation(forKey: "clipboard.slide") != nil, "entrance missing")
        }
        for index in fields.indices {
            controller.state.select(service.entries[index].id)
            controller.performSelection("queue")
        }
        try require(service.stack.map(\.entry.text) == fields, "sequential selection")
        service.moveEarlier(service.stack[2].id)
        let expected = [fields[0], fields[2], fields[1]]
        try require(service.stack.map(\.entry.text) == expected, "move earlier")
        controller.close(animated: true)
        controller.toggle()
        try require(controller.isShown && controller.panel.isVisible && !controller.panel.ignoresMouseEvents, "interrupted exit")
        controller.close()
        try ShortcutSmokeChecks.export(controller.content(), size: NSSize(width: 800, height: 300),
                                       name: "clipboard-queue-bottom", destination: destination)
        model.clipboardPanel.layout = .vertical
        try ShortcutSmokeChecks.export(controller.content(), size: NSSize(width: 530, height: 670),
                                       name: "clipboard-queue-list", destination: destination, dark: true)
        try ShortcutSmokeChecks.export(ClipboardPage(service: service, shortcuts: model.shortcuts, showPanel: {}),
                                       size: NSSize(width: 730, height: 670), name: "clipboard-queue-main", destination: destination)

        let head = service.stack[0]
        service.submitNext { _, finish in finish(false) }
        try require(service.stack.first?.id == head.id && service.lastSent == nil, "failed submission consumed head")
        func sendToPrivateBoard() {
            service.submitNext { item, finish in finish(service.copy(item.entry, to: board)) }
        }
        let keyWindow = NSApp.keyWindow
        sendToPrivateBoard()
        try require(service.lastSent?.id == head.id && service.stackCount == 2, "successful submission did not advance")
        guard let progress = NSApp.windows.compactMap({ $0 as? ClipboardQueueProgress }).first(where: \.isVisible) else {
            throw UserFacingError("Clipboard queue smoke: progress missing")
        }
        try require(!progress.canBecomeKey && NSApp.keyWindow === keyWindow, "progress stole focus")
        service.putBack()
        try require(service.stack.first?.id == head.id && service.lastSent == nil, "put back")
        service.enqueue(head.entry)
        try require(service.stack.last?.id != head.id && service.stackCount == 4, "duplicate identity")
        service.removeQueued(service.stack[3].id)
        for (index, text) in expected.enumerated() {
            sendToPrivateBoard()
            try require(board.string(forType: .string) == text, "wrong item submitted")
            if let target {
                guard !target.isTerminated, let source = CGEventSource(stateID: .privateState),
                      let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else {
                    throw UserFacingError("Clipboard queue smoke: missing fixture target")
                }
                for key in [down, up] {
                    key.flags = .maskCommand
                    key.setIntegerValueField(.eventSourceUserData, value: 0x49545053)
                    key.postToPid(target.processIdentifier)
                }
                let receipt = NSPasteboard.PasteboardType("app.itools.fixture.receipt")
                let deadline = Date().addingTimeInterval(2)
                while board.string(forType: receipt) == nil, Date() < deadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                }
                try require(board.string(forType: receipt) == expected.prefix(index + 1).joined(separator: "\n"),
                            "fixture input \(index + 1) did not receive the queued text")
            }
        }
        if live { print("PASS: three native text inputs in the separate fixture received reordered entries from the private board") }
        try require(service.stack.isEmpty && service.lastSent?.entry.text == expected.last, "last item not recoverable")
        service.dismissLastSent()
        let a = service.entries[0], b = service.entries[1], c = service.entries[2]
        service.enqueue(a); service.enqueue(b); service.enqueue(a)
        var prompts: [Int] = []
        service.delete(c) { prompts.append($0.pending.count); return .cancel }
        try require(prompts.isEmpty && service.entries == [a, b], "unrelated history deletion prompted")
        service.delete(a) { prompts.append($0.pending.count); return .cancel }
        try require(prompts == [2] && service.entries == [a, b] && service.stackCount == 3, "cancel or duplicate count")
        service.delete(b) { prompts.append($0.pending.count); return .historyOnly }
        try require(prompts == [2, 1] && service.entries == [a] && service.stack.map(\.entry) == [a, b, a],
                    "history-only deletion consumed a queued item")
        let pending = service.stack.first?.id, before = board.changeCount
        if let target, AXIsProcessTrusted() {
            for editable in [false, true] {
                DistributedNotificationCenter.default().postNotificationName(
                    .init("app.itools.scrollfixturedebug.focusText"), object: String(target.processIdentifier),
                    userInfo: ["editable": editable], deliverImmediately: true)
                let deadline = Date().addingTimeInterval(2)
                repeat {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                } while Date() < deadline && QueuePasteTarget.isReadOnly(pid: target.processIdentifier) == editable
                try require(QueuePasteTarget.isReadOnly(pid: target.processIdentifier) != editable,
                            "fixture focused NSTextView editable=\(editable) was misclassified")
            }
            print("PASS: native AX check distinguishes read-only and writable fields in the private fixture")
        }
        let readOnly = QueuePasteTarget.isReadOnly(role: kAXTextAreaRole, enabled: true, editable: nil,
                                                  valueSettable: false, selectionSettable: false)
        service.submitNext { item, finish in finish(!readOnly && service.copy(item.entry, to: board)) }
        try require(service.stack.first?.id == pending && service.lastSent == nil && board.changeCount == before,
                    "read-only input changed queue or clipboard")
        try require(QueuePasteTarget.isReadOnly(role: kAXTextFieldRole, enabled: true, editable: false,
                                                valueSettable: nil, selectionSettable: nil) &&
                    !QueuePasteTarget.isReadOnly(role: kAXTextAreaRole, enabled: true, editable: nil,
                                                 valueSettable: false, selectionSettable: true) &&
                    !QueuePasteTarget.isReadOnly(role: nil, enabled: nil, editable: nil,
                                                 valueSettable: nil, selectionSettable: nil),
                    "read-only, editable or unknown target misclassified")
        service.delete(a) { prompts.append($0.pending.count); return .includingQueue }
        try require(prompts == [2, 1, 2] && service.entries.isEmpty && service.stack.map(\.entry) == [b],
                    "including queue did not remove exactly the matching copies")
        sendToPrivateBoard()
        service.putBack()
        try require(service.stack.map(\.entry) == [b] && service.lastSent == nil, "cannot put back after deleting history")
        service.enqueue(a)
        sendToPrivateBoard()
        service.entries = [c]
        service.clearIncludingQueue()
        try require(service.entries.isEmpty && service.stack.isEmpty && service.lastSent == nil && !progress.isVisible,
                    "clear left stale entries or progress")
        try require(NSPasteboard.general.changeCount == count, "system pasteboard changed")
        print("PASS: independent queue histories, duplicate counts, cancel, selective removal, read-only/unknown inputs, put back and clear")
        print("PASS: animated clipboard panel, queue selection/reorder/removal, independent duplicates, private pasteboard ordering, failed submission, non-key progress and put back")
    }
}
