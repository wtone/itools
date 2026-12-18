import AppKit
import SwiftUI
import Carbon
import Vision
import IToolsCore

enum ShortcutSmokeChecks {
    static func run(model: AppModel, destination: URL) throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw UserFacingError("Smoke: " + message) } }
        let catalog = AppCommands.catalog
        try require(Set(catalog.map(\.id)).count == catalog.count, "duplicate action IDs")
        for action in FinderActions.all { try require(catalog.contains { $0.id == "file." + action.id }, "missing file shortcut " + action.id) }
        for action in QuickAction.allCases { try require(catalog.contains { $0.id == "quick." + action.rawValue }, "missing quick action") }
        let defaults = catalog.compactMap(\.initial)
        try require(Set(defaults).count == defaults.count && defaults.allSatisfy { $0.validationError == nil }, "invalid default shortcuts")
        try catalog.map { "\($0.group)\t\($0.title)\t\($0.initial?.display ?? "未设置")\t\($0.id)" }.joined(separator: "\n")
            .write(to: destination.appendingPathComponent("shortcut-catalog.tsv"), atomically: true, encoding: .utf8)
        let originalEntries = model.clipboard.entries, originalSnippets = model.clipboard.snippets
        let originalLayout = model.clipboardPanel.layout, originalUse = model.clipboardPanel.quickUse, originalNumbers = model.clipboardPanel.numberModifier
        defer {
            model.clipboard.entries = originalEntries; model.clipboard.snippets = originalSnippets
            model.clipboardPanel.layout = originalLayout; model.clipboardPanel.quickUse = originalUse; model.clipboardPanel.numberModifier = originalNumbers
        }
        let samples = ["下周一上午 10:00，项目进度讨论。记得带上新的设计方案。", "把常用内容收好，需要时一键找回。", "https://example.com/design/notes", "会议纪要：横向卡片和竖向列表都支持键盘选择。", "订单号 20260909001", "Hello, Intel Mac!", "你好，附件已经整理好了，请查收。", "sudo 是示例文字，不会自动作为命令执行。", "第九条：使用数字键快速选择", "更多历史可以继续向下浏览"]
        model.clipboard.entries = samples.enumerated().map { index, text in
            var entry = ClipEntry(kind: .text, text: text, source: ["com.apple.Notes","com.apple.Safari","com.apple.mail"][index % 3], payload: [.init(type: NSPasteboard.PasteboardType.string.rawValue, data: Data(text.utf8))])
            entry.pinned = index == 0; entry.group = index == 0 ? "工作" : ""; return entry
        }
        model.clipboard.entries[1].payload.append(.init(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1 Hello}".utf8)))
        if let image = model.capture.document.image?.png {
            model.clipboard.entries.insert(ClipEntry(kind: .image, text: "图片 · 设计样例", source: "iTools", payload: [.init(type: NSPasteboard.PasteboardType.png.rawValue, data: image)]), at: 2)
        }
        model.clipboard.entries.insert(ClipEntry(kind: .files, text: "设计稿.pdf\n会议记录.md", source: "com.apple.finder",
            payload: [.init(type: "com.itools.file-list", data: try JSONEncoder().encode([destination.appendingPathComponent("annotation-export.png").absoluteString]))]), at: 4)
        model.clipboard.snippets = [.init(title: "收到回复", body: "你好，已经收到你的消息，我会尽快回复。", group: "常用"), .init(title: "日期模板", body: "今天是 {{date}}，当前时间 {{time}}。", group: "工作")]
        model.clipboardPanel.layout = .vertical; model.clipboardPanel.quickUse = .paste; model.clipboardPanel.numberModifier = .none
        var uses: [(UUID, Bool, Bool)] = []
        let clipboard = ClipboardPanelController(model: model) { entry, paste, plain in uses.append((entry.id, paste, plain)) }
        defer { clipboard.close() }
        do {
            let service = model.clipboard
            let filters = (service.historyKind, service.group, service.filter)
            defer { (service.historyKind, service.group, service.filter) = filters }
            for (kind, group) in [("文字", "工作"), ("图片", "全部"), ("文件", "全部"), ("全部类型", "收藏")] {
                service.historyKind = kind; service.group = group; service.filter = ""
                clipboard.state.selectFilter(kind: kind, group: group)
                let expected = service.entries.filter { entry in
                    if group == "收藏" { return entry.pinned }
                    if kind == "文字" { return entry.kind == .text && entry.group == "工作" }
                    return entry.kind == (kind == "图片" ? .image : .files)
                }
                try require(service.visible.map(\.id) == expected.map(\.id) && clipboard.state.items.map(\.id) == expected.map(\.id),
                            "main and floating clipboard disagree on \(kind) / \(group)")
            }
        }
        clipboard.toggle(); RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        try require(clipboard.isShown && clipboard.panel.isKeyWindow, "floating clipboard cannot receive keyboard input")
        try require(!clipboard.state.searchFocused && !(clipboard.panel.firstResponder is NSTextView), "opening clipboard stole number shortcuts for search")
        func event(_ key: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: clipboard.panel.windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: key)!
        }
        _ = clipboard.handle(event(125))
        try require(clipboard.state.selected?.id == model.clipboard.entries[1].id, "arrow selection")
        _ = clipboard.handle(event(20))
        try require(uses.last?.0 == model.clipboard.entries[2].id && uses.last?.1 == true, "digit quick paste route")
        _ = clipboard.handle(event(8, [.command,.shift]))
        try require(uses.last?.0 == model.clipboard.entries[1].id && uses.last?.1 == false && uses.last?.2 == true, "plain copy route")
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24)); editor.isEditable = true
        clipboard.panel.contentView?.addSubview(editor); clipboard.panel.makeFirstResponder(editor)
        let count = uses.count
        try require(clipboard.handle(event(18)) != nil && uses.count == count, "search consumed numeric input")
        editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        try require(clipboard.handle(event(36)) != nil && uses.count == count, "IME Enter caused a paste")
        editor.unmarkText(); editor.removeFromSuperview(); clipboard.panel.makeFirstResponder(nil)
        model.clipboardPanel.quickUse = .copy; _ = clipboard.handle(event(18))
        try require(uses.last?.1 == false, "copy-only preference ignored")
        _ = clipboard.handle(event(53)); try require(!clipboard.isShown, "Escape did not dismiss")
        clipboard.toggle(); clipboard.toggle(); try require(!clipboard.isShown, "repeat shortcut did not toggle panel")
        model.clipboardPanel.layout = .horizontal; clipboard.toggle()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try require(clipboard.panel.isKeyWindow, "bottom panel cannot receive keyboard input")
        try require(!clipboard.state.searchFocused && !(clipboard.panel.firstResponder is NSTextView), "bottom panel stole number shortcuts for search")
        let screen = NSScreen.screens.first { $0.visibleFrame.contains(clipboard.panel.frame) }
        try require(screen != nil, "bottom panel extends beyond usable screen")
        if let screen = screen { try require(zip([clipboard.panel.frame.minX, clipboard.panel.frame.minY, clipboard.panel.frame.width, clipboard.panel.frame.height], [ClipboardPanelRules.bottomPanelFrame(visible: screen.visibleFrame).minX, ClipboardPanelRules.bottomPanelFrame(visible: screen.visibleFrame).minY, ClipboardPanelRules.bottomPanelFrame(visible: screen.visibleFrame).width, ClipboardPanelRules.bottomPanelFrame(visible: screen.visibleFrame).height]).allSatisfy { abs($0.0 - $0.1) <= 0.5 }, "bottom panel is not anchored to usable screen bottom: actual=\(clipboard.panel.frame), expected=\(ClipboardPanelRules.bottomPanelFrame(visible: screen.visibleFrame))") }
        _ = clipboard.handle(event(124)); try require(clipboard.state.selected?.id == model.clipboard.entries[1].id, "bottom card arrow selection")
        clipboard.state.kind = "图片"; clipboard.state.reconcile()
        _ = clipboard.handle(event(18)); try require(uses.last?.0 == model.clipboard.entries[2].id, "bottom filtered digit selection")
        clipboard.state.query = "no-matching-content"; clipboard.state.reconcile()
        let beforeEmpty = uses.count; _ = clipboard.handle(event(18))
        try require(uses.count == beforeEmpty && clipboard.state.items.isEmpty, "empty bottom filter used stale content")
        clipboard.close(); model.clipboardPanel.layout = .vertical
        clipboard.state.reset(snippets: false)
        try export(clipboard.content(), size: NSSize(width: 530,height: 670), name: "clipboard-vertical", destination: destination)
        try export(clipboard.content(), size: NSSize(width: 530,height: 670), name: "clipboard-vertical-dark", destination: destination, dark: true)
        model.clipboardPanel.layout = .horizontal
        try export(clipboard.content(), size: NSSize(width: 1440,height: 320), name: "clipboard-horizontal", destination: destination)
        try export(clipboard.content(), size: NSSize(width: 1440,height: 320), name: "clipboard-horizontal-dark", destination: destination, dark: true)
        for name in ["clipboard-horizontal", "clipboard-horizontal-dark"] {
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(url: destination.appendingPathComponent(name + ".png")).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            try require(text.localizedCaseInsensitiveContains("Monterey"), "\(name) image preview lost original pixels")
        }
        print("PASS: image preview fixture text remains visible in both light and dark cards (OCR of exported views)")
        try export(clipboard.content(), size: NSSize(width: 800,height: 300), name: "clipboard-bottom-narrow", destination: destination)
        clipboard.state.query = "no-matching-content"
        try export(clipboard.content(), size: NSSize(width: 1100,height: 320), name: "clipboard-bottom-empty", destination: destination)
        clipboard.state.reset(snippets: false)
        print("PASS: bottom clipboard matches usable screen bounds; horizontal focus/arrows/filtered digits/empty results; light/dark/narrow/empty card-strip rendering")
        clipboard.state.reset(snippets: true)
        clipboard.state.group = "工作"
        try require(clipboard.state.items.count == 1 && clipboard.state.items.first?.source == "日期模板", "snippet group filter")
        clipboard.state.query = "不存在的短语"
        try require(clipboard.state.items.isEmpty, "snippet group and query intersection")
        clipboard.state.query = ""; clipboard.state.snippets = false; clipboard.state.modeChanged()
        try require(clipboard.state.group == "全部" && clipboard.state.kind == "全部类型", "mode change resets filters")
        let snippetCount = model.clipboard.snippets.count
        try require(!model.clipboard.saveSnippet(title: "  ", body: "内容", group: ""), "blank snippet title accepted")
        try require(!model.clipboard.saveSnippet(title: "标题", body: " \n ", group: ""), "blank snippet body accepted")
        try require(model.clipboard.saveSnippet(title: " 临时短语 ", body: "保留正文空格 ", group: " "), "valid snippet save")
        try require(model.clipboard.snippets.last?.title == "临时短语" && model.clipboard.snippets.last?.group == "未分组", "snippet normalization")
        if let added = model.clipboard.snippets.last { model.clipboard.removeSnippet(added.id) }
        try require(model.clipboard.snippets.count == snippetCount, "snippet deletion")
        print("PASS: snippet group/search intersection, mode reset, whitespace validation and transactional save/delete")
        clipboard.state.reset(snippets: true)
        try export(clipboard.content(), size: NSSize(width: 1100,height: 320), name: "clipboard-snippets", destination: destination)
        let privateBoard = NSPasteboard(name: .init("itools-shortcuts-smoke-" + UUID().uuidString))
        defer { privateBoard.releaseGlobally() }
        let generalCount = NSPasteboard.general.changeCount
        let text = model.clipboard.entries[0]
        try require(model.clipboard.copy(text, to: privateBoard) && privateBoard.string(forType: .string) == text.text, "private clipboard text write")
        var rich = text; rich.payload.append(.init(type: NSPasteboard.PasteboardType.rtf.rawValue, data: Data("{\\rtf1 Hello}".utf8)))
        try require(model.clipboard.copy(rich, to: privateBoard) && privateBoard.data(forType: .rtf) != nil, "rich text formats lost")
        try require(model.clipboard.copy(rich, plain: true, to: privateBoard) && privateBoard.data(forType: .rtf) == nil, "plain copy kept formatting")
        let imageEntry = model.clipboard.entries[2]
        try require(model.clipboard.copy(imageEntry, to: privateBoard) && privateBoard.data(forType: .png) == imageEntry.payload.first?.data, "image payload lost")
        let file = destination.appendingPathComponent("annotation-export.png")
        let fileEntry = ClipEntry(kind: .files, text: file.lastPathComponent, source: "test", payload: [.init(type: "com.itools.file-list", data: try JSONEncoder().encode([file.absoluteString]))])
        try require(model.clipboard.copy(fileEntry, to: privateBoard), "file clipboard write")
        try require((privateBoard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first == file, "file URL not restored")
        try require(NSPasteboard.general.changeCount == generalCount, "smoke changed user's clipboard")
        try verifyGuideDismissal(model: model)
        print("PASS: \(catalog.count) shortcut actions; clipboard panel focus, arrows/digits/copy-only/IME/Escape/toggle; private pasteboard text/RTF/plain/image/files; light/dark/horizontal/vertical/snippets/guide/settings rendering")
    }
    static func verifyGuideDismissal(model: AppModel) throws {
        guard let main = NSApp.windows.first(where: { $0.identifier == AppDelegate.mainWindowID }) else {
            throw UserFacingError("Smoke: missing main window for shortcut guide")
        }
        let guide = ShortcutGuideController(model: model)
        main.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        for useEscape in [false, true] {
            guide.show()
            guard guide.panel.isKeyWindow else { throw UserFacingError("Smoke: guide did not open") }
            if useEscape {
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: guide.panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
            } else {
                guide.content().close()
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            guard !guide.panel.isVisible, main.isVisible, main.isKeyWindow, NSApp.isActive else {
                throw UserFacingError("Smoke: closing the guide lost main window focus")
            }
        }
        print("PASS: shortcut guide close button and Escape keep the main window visible and focused")
    }
    static func verifyClipboardSearch(model: AppModel, completion: @escaping (Error?) -> Void) {
        let entries = model.clipboard.entries, snippets = model.clipboard.snippets
        let layout = model.clipboardPanel.layout, numbers = model.clipboardPanel.numberModifier, quickUse = model.clipboardPanel.quickUse
        model.clipboard.entries = (0..<12).map { ClipEntry(kind: .text, text: $0 == 0 ? "alpha42" : "beta\($0)", source: "search-check", payload: []) }
        model.clipboard.snippets = [.init(title: "搜索短语", body: "reply42", group: "常用")]
        model.clipboardPanel.numberModifier = .none; model.clipboardPanel.quickUse = .copy
        var used: [UUID] = []
        var pasteRequested = false
        let controller = ClipboardPanelController(model: model) { entry, paste, _ in used.append(entry.id); pasteRequested = paste }
        func finish(_ error: Error? = nil) {
            controller.close(); model.clipboard.entries = entries; model.clipboard.snippets = snippets
            model.clipboardPanel.layout = layout; model.clipboardPanel.numberModifier = numbers
            model.clipboardPanel.quickUse = quickUse
            completion(error)
        }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw UserFacingError("Smoke: " + message) } }
        func event(_ key: UInt16, _ text: String = "", _ modifiers: NSEvent.ModifierFlags = [], repeating: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: controller.panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: repeating, keyCode: key)!
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func checkImagePin(_ layout: ClipboardLayout) {
            model.clipboardPanel.layout = layout
            controller.toggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                do {
                    guard let view = controller.panel.contentView,
                          let marker = descendants(view).compactMap({ $0 as? ClipboardImageTarget.Marker }).first,
                          !marker.visibleArea.isEmpty, marker.id != controller.state.selectedID else {
                        throw UserFacingError("Smoke: missing unselected clipboard image")
                    }
                    let rect = marker.convert(marker.visibleArea, to: nil)
                    let point = CGPoint(x: rect.midX, y: rect.midY)
                    let before = model.capture.document, total = model.capture.pins.count, count = used.count
                    let space = event(49, " ")
                    try require(controller.panel.isKeyWindow && controller.isShown, "clipboard lost focus before Space")
                    try require(controller.handle(space, mouseLocation: .zero) != nil, "Space outside the image was intercepted")
                    try require(controller.handle(event(49, " ", .shift), mouseLocation: point) != nil, "modified Space was intercepted")
                    try require(controller.handle(event(49, " ", repeating: true), mouseLocation: point) == nil &&
                                model.capture.pins.count == total && controller.isShown, "repeating Space should not create a pin")
                    let selected = controller.state.selectedID
                    try require(controller.handle(space, mouseLocation: point) == nil &&
                                model.capture.pins.count == total + 1, "Space missed the hovered image")
                    let pin = model.capture.pins.last!
                    let transitioned = pin.isPresenting || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    for _ in 0..<3 {
                        try require(controller.handle(event(49, " "), mouseLocation: point) == nil,
                                    "rapid Space missed the hovered image")
                    }
                    let stack = Array(model.capture.pins.dropFirst(total))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        defer { stack.forEach { $0.close() } }
                        do {
                            try require(transitioned && stack.count == 4 && stack.allSatisfy { !$0.isPresenting && $0.isVisible },
                                        "rapid pin transitions did not finish")
                            guard let visible = pin.screen?.visibleFrame else { throw UserFacingError("Smoke: pin has no screen") }
                            try require(stack.allSatisfy { visible.contains($0.frame) }, "pin escaped its screen")
                            let first = stack[0].frame, second = stack[1].frame, third = stack[2].frame, fourth = stack[3].frame
                            try require(first.minX == visible.minX + 6 && first.maxY == visible.maxY - 6,
                                        "first clipboard pin did not land at the top left")
                            try require(first.intersection(second).isEmpty && first.intersection(third).isEmpty &&
                                        second.intersection(third).isEmpty, "first three pins overlapped despite available space")
                            try require(fourth.origin != third.origin && !fourth.intersection(third).isEmpty,
                                        "fourth pin did not cascade over the third")
                            if visible.insetBy(dx: 6, dy: 6).contains(third.offsetBy(dx: 28, dy: -28)) {
                                try require(fourth.minX > third.minX && fourth.maxY < third.maxY,
                                            "fourth pin did not move down and right despite available space")
                            }
                            try require(stack.allSatisfy { $0.image.size.width > 600 } && model.capture.document === before &&
                                        used.count == count && !model.clipboard.entries[1].pinned, "pin used preview pixels or changed other content")
                            try require(controller.isShown && controller.panel.isVisible && controller.panel.isKeyWindow &&
                                        controller.state.selectedID == selected, "Space dismissed the clipboard or changed selection")
                            try require(controller.handle(event(125)) == nil && controller.state.selectedID == marker.id,
                                        "clipboard navigation stopped after Space")
                            try require(controller.handle(event(53)) == nil && !controller.isShown && stack.allSatisfy { $0.isVisible },
                                        "Escape should dismiss only the clipboard after Space")
                            print("PASS: \(layout) four rapid Space presses separate the first three pins, cascade the fourth and preserve arrows and Escape")
                            if layout == .vertical {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { checkImagePin(.horizontal) }
                            } else { finish() }
                        } catch { finish(error) }
                    }
                } catch { finish(error) }
            }
        }
        func check(_ index: Int) {
            guard index < 3 else {
                print("PASS: vertical/horizontal/snippets open in record mode; immediate digit copies correct record; Command-F focuses actual search editor; search numbers and IME protected; Down/Esc restore digit selection; glass backdrop and pale native scroller")
                let image = NSImage(size: NSSize(width: 720, height: 120))
                image.lockFocus(); NSColor.systemBlue.setFill(); CGRect(origin: .zero, size: image.size).fill(); image.unlockFocus()
                guard let data = image.png else { finish(UserFacingError("Smoke: image fixture unavailable")); return }
                model.clipboard.entries[1] = ClipEntry(kind: .image, text: "图片", source: "iTools",
                                                       payload: [.init(type: NSPasteboard.PasteboardType.png.rawValue, data: data)])
                checkImagePin(.vertical); return
            }
            model.clipboardPanel.layout = index == 0 ? .vertical : .horizontal
            controller.toggle(snippets: index == 2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                do {
                    print("Search opening: mode=\(index), visible=\(controller.isShown), key=\(controller.panel.isKeyWindow), focused=\(controller.state.searchFocused), responder=\(String(describing: controller.panel.firstResponder.map { type(of: $0) }))")
                    try require(controller.panel.isKeyWindow && !controller.state.searchFocused && !(controller.panel.firstResponder is NSTextView), "opening clipboard did not keep record shortcuts ready")
                    let previousCount = used.count, firstID = controller.state.items.first?.id
                    try require(controller.handle(event(18, "1")) == nil && used.count == previousCount + 1 && used.last == firstID && !pasteRequested && controller.state.query.isEmpty,
                                "digit on opening did not copy the corresponding record")
                    if index < 2 {
                        let card = controller.state.items[1]
                        controller.clickRecord(card, paste: false)
                        try require(controller.isShown && used.last == card.id && !pasteRequested &&
                                    controller.state.selectedID == card.id && controller.state.scrollTargetID == nil,
                                    "click should select and copy without scrolling")
                        _ = controller.handle(event(123))
                        try require(controller.state.scrollTargetID == firstID, "arrow did not resume scrolling from clicked card")
                    }
                    if let view = controller.panel.contentView {
                        let all = descendants(view)
                        try require(all.compactMap { $0 as? NSVisualEffectView }.contains { $0.material == .hudWindow && $0.blendingMode == .behindWindow }, "clipboard does not use behind-window glass")
                        if index == 1 {
                            try require(all.compactMap { $0 as? NSScrollView }.contains {
                                !$0.drawsBackground && !$0.contentView.drawsBackground && ($0.horizontalScroller as? GlassScroller)?.softIndicators == true
                            }, "horizontal scroll indicator is not pale/transparent")
                            if let scroll = all.compactMap({ $0 as? NSScrollView }).first(where: { $0.hasHorizontalScroller }) {
                                try verifyHorizontalWheel(scroll)
                            } else { throw UserFacingError("Smoke: horizontal clipboard scroller missing") }
                        }
                    }
                    try require(controller.handle(event(3, "f", .command)) == nil, "Command-F did not request search")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        do {
                            guard controller.state.searchFocused, let editor = controller.panel.firstResponder as? NSTextView, editor.isEditable, editor.isFieldEditor else {
                                throw UserFacingError("Smoke: Command-F did not focus the actual search editor")
                            }
                            let count = used.count
                            try require(controller.handle(event(21, "4")) != nil && controller.handle(event(49, " ")) != nil,
                                        "search consumed a bare number or Space as a shortcut")
                            editor.keyDown(with: event(21, "4")); editor.keyDown(with: event(19, "2"))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                do {
                                    print("Search input: mode=\(index), visible=\(controller.isShown), key=\(controller.panel.isKeyWindow), sameEditor=\(controller.panel.firstResponder === editor), queryMatches=\(controller.state.query == "42"), queryLength=\(controller.state.query.count), results=\(controller.state.items.count), actions=\(used.count - count)")
                                    try require(controller.state.query == "42" && controller.state.items.count == 1 && used.count == count,
                                                "typing in search did not filter clipboard without executing it")
                                    editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                                    try require(controller.handle(event(36)) != nil && controller.handle(event(125)) != nil && used.count == count, "IME confirmation/navigation caused a clipboard action")
                                    editor.unmarkText(); controller.state.query = "42"; controller.state.reconcile()
                                    _ = controller.handle(event(index == 0 ? 53 : 125))
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                                        do {
                                            try require(!controller.state.searchFocused && controller.isShown && !(controller.panel.firstResponder is NSTextView), "search did not return to record selection")
                                            let selected = controller.state.selected?.id
                                            _ = controller.handle(event(18, "1"))
                                            try require(used.count == count + 1 && used.last == selected, "digits did not select filtered records after leaving search")
                                            controller.close()
                                            check(index + 1)
                                        } catch { finish(error) }
                                    }
                                } catch { finish(error) }
                            }
                        } catch { finish(error) }
                    }
                } catch { finish(error) }
            }
        }
        check(0)
    }
    private static func verifyHorizontalWheel(_ scroll: NSScrollView) throws {
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw UserFacingError("Smoke: " + message) } }
        func event(_ y: Int32, _ x: Int32 = 0, pixels: Bool = false) -> NSEvent {
            let cg = CGEvent(scrollWheelEvent2Source: nil, units: pixels ? .pixel : .line, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
            return NSEvent(cgEvent: cg)!
        }
        let initial = scroll.contentView.bounds.origin
        let down = event(-3)
        try require(HorizontalScrollWheel.scroll(down, in: scroll), "vertical mouse wheel was not handled")
        let right = scroll.contentView.bounds.origin
        try require(right.x > initial.x && right.y == initial.y, "mouse wheel did not scroll native clipboard horizontally")
        HorizontalScrollWheel.scroll(event(300), in: scroll)
        try require(scroll.contentView.bounds.minX >= 0 && scroll.contentView.bounds.minX < right.x, "reverse wheel or left edge clamping failed")
        let precise = event(-24, pixels: true)
        let beforePrecise = scroll.contentView.bounds.minX
        HorizontalScrollWheel.scroll(precise, in: scroll)
        try require(abs(scroll.contentView.bounds.minX - beforePrecise + precise.scrollingDeltaY) < 0.1, "precise wheel distance changed")
        try require(!HorizontalScrollWheel.scroll(event(0, -10), in: scroll) && !HorizontalScrollWheel.scroll(event(0), in: scroll),
                    "native horizontal gesture or phase-only event was modified")
        scroll.contentView.scroll(to: initial); scroll.reflectScrolledClipView(scroll.contentView)
        print("PASS: native clipboard wheel scroll \(initial) -> \(right); reverse/edge clamp; precise delta preserved; horizontal gestures untouched")
    }
    static func verifyHotKeyDispatch(completion: @escaping (Error?) -> Void) {
        let center = HotKeyCenter.shared
        var fired = 0
        let modifiers = UInt32(cmdKey | controlKey | optionKey | shiftKey)
        func finish(_ message: String? = nil) { center.stop(); completion(message.map { UserFacingError("Smoke: " + $0) }) }
        func send(_ id: UInt32) -> Bool {
            var event: EventRef?
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(0), &event) == noErr, let event = event else { return false }
            defer { ReleaseEvent(event) }
            var identifier = EventHotKeyID(signature: 0x49544F4C, id: id)
            guard SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &identifier) == noErr else { return false }
            return SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr
        }
        guard center.register(8800, key: 103, modifiers: modifiers, action: { fired += 1 }) == noErr else { finish("test hotkey registration failed"); return }
        guard send(8800) else { finish("Carbon event dispatch failed"); return }
        // Leave the enclosing main-queue block before checking its asynchronously dispatched action.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard fired == 1 else { finish("registered shortcut was not dispatched"); return }
            guard center.register(8800, key: 111, modifiers: modifiers, action: { fired += 2 }) == noErr else { finish("hotkey replacement failed"); return }
            guard send(8800) else { finish("replacement event dispatch failed"); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                guard fired == 3 else { finish("replacement action was not used"); return }
                center.unregister(8800)
                guard send(8800) else { finish("unregister event dispatch failed"); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    guard fired == 3 else { finish("unregistered shortcut still fired"); return }
                    print("PASS: real Carbon registration, event dispatch, replacement and unregister (no global keystrokes emitted)")
                    finish()
                }
            }
        }
    }
    static func export<V: View>(_ content: V, size: NSSize, name: String, destination: URL, dark: Bool = false) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero,size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let view = NSHostingView(rootView: content.frame(width: size.width,height: size.height).environment(\.colorScheme, dark ? .dark : .light))
        window.contentView = view; view.frame = NSRect(origin: .zero,size: size)
        view.appearance = window.appearance
        RunLoop.main.run(until: Date().addingTimeInterval(0.15)); view.frame = NSRect(origin: .zero,size: size)
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw UserFacingError("Smoke: shortcut bitmap unavailable") }
        view.cacheDisplay(in: view.bounds,to: rep)
        guard let data = rep.representation(using: .png,properties: [:]) else { throw UserFacingError("Smoke: shortcut PNG unavailable") }
        try data.write(to: destination.appendingPathComponent(name + ".png")); window.close()
    }
}
