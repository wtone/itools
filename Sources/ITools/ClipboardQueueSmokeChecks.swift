import AppKit
import SwiftUI
import IToolsCore

enum ClipboardQueueSmokeChecks {
    static func run(model: AppModel, destination: URL) throws {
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
        try require(NSPasteboard.general.changeCount == count, "system pasteboard changed")
        print("PASS: animated clipboard panel, queue selection/reorder/removal, independent duplicates, private pasteboard ordering, failed submission, non-key progress and put back")
    }
}
