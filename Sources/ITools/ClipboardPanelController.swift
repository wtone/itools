import AppKit
import SwiftUI
import Combine
import IToolsCore
import QuartzCore

enum ClipboardMotion {
    static func slide(_ view: NSView, entering: Bool, horizontal: Bool = false) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let distance: CGFloat = horizontal ? 18 : (layer.superlayer?.isGeometryFlipped == true ? 16 : -16)
        let shift = CABasicAnimation(keyPath: horizontal ? "transform.translation.x" : "transform.translation.y")
        shift.fromValue = entering ? distance : 0
        shift.toValue = entering ? 0 : distance
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = entering ? 0 : 1
        fade.toValue = entering ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [shift, fade]
        group.timingFunction = CAMediaTimingFunction(name: entering ? .easeOut : .easeIn)
        group.duration = entering ? 0.18 : 0.12
        group.isRemovedOnCompletion = entering
        group.fillMode = .forwards
        layer.add(group, forKey: "clipboard.slide")
    }
}

final class FloatingToolPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init(title: String) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = title; titleVisibility = .hidden; titlebarAppearsTransparent = true
        isOpaque = false; backgroundColor = .clear; hasShadow = true; titlebarSeparatorStyle = .none
        isReleasedWhenClosed = false; isFloatingPanel = true; level = .floating; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; isMovableByWindowBackground = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true; standardWindowButton(.zoomButton)?.isHidden = true
    }
    func place(size: NSSize, anchor: NSPoint? = nil) {
        let point = anchor ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1100, height: 800)
        setFrame(ClipboardPanelRules.panelFrame(size: size, visible: visible, anchor: point), display: true)
    }
}

final class ClipboardPanelState: ObservableObject {
    @Published var query = ""
    @Published var group = "全部"
    @Published var kind = "全部类型"
    @Published var snippets = false
    @Published private var selection: (id: UUID?, reveal: Bool) = (nil, false)
    var selectedID: UUID? { selection.id }
    var scrollTargetID: UUID? { selection.reveal ? selection.id : nil }
    func select(_ id: UUID?, reveal: Bool = true) { selection = (id, reveal) }
    @Published var searchFocused = false
    @Published var feedback = ""
    @Published var copiedID: UUID?
    private(set) var snippetSession = ClipboardService.SnippetSession()
    let service: ClipboardService
    init(service: ClipboardService) { self.service = service }
    var items: [ClipEntry] {
        if snippets {
            return service.snippets.filter { (group == "全部" || $0.group == group) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.body.localizedCaseInsensitiveContains(query)) }
                .map { snippet in
                    var entry = ClipEntry(kind: .text, text: snippet.body, source: snippet.title, payload: [])
                    entry.id = snippet.id; entry.group = snippet.group; return entry
                }
        }
        return service.history(query: query, kind: kind, group: group)
    }
    var groups: [String] {
        snippets ? ["全部"] + Set(service.snippets.map(\.group)).filter { $0 != "全部" }.sorted() : service.groups
    }
    func modeChanged() { group = "全部"; kind = "全部类型"; feedback = ""; copiedID = nil; select(items.first?.id) }
    var selected: ClipEntry? { items.first { $0.id == selectedID } ?? items.first }
    func reset(snippets: Bool) {
        snippetSession = ClipboardService.SnippetSession()
        self.snippets = snippets; query = ""; group = "全部"; kind = "全部类型"
        select(items.first?.id); searchFocused = false; feedback = ""; copiedID = nil
    }
    func reconcile() { if !items.contains(where: { $0.id == selectedID }) { select(items.first?.id) } }
    func selectFilter(kind nextKind: String, group nextGroup: String) {
        kind = nextKind; group = nextGroup; select(items.first?.id)
        feedback = ""; copiedID = nil
    }
    func move(_ delta: Int) {
        let list = items
        guard !list.isEmpty else { select(nil); return }
        let index = list.firstIndex { $0.id == selected?.id } ?? 0
        select(list[ClipboardPanelRules.movedIndex(index, delta: delta, count: list.count)].id)
    }
}

final class ClipboardPanelController: NSObject, NSWindowDelegate {
    let model: AppModel
    let state: ClipboardPanelState
    let panel = FloatingToolPanel(title: "iTools 剪贴板历史")
    private var target: NSRunningApplication?
    private var eventMonitor: Any?
    private var observations = Set<AnyCancellable>()
    private var showing = false
    private var closing = false
    private var pendingHide: DispatchWorkItem?
    private var presentationScreenID: NSNumber?
    private let selectionHandler: ((ClipEntry, Bool, Bool) -> Void)?
    init(model: AppModel, selectionHandler: ((ClipEntry, Bool, Bool) -> Void)? = nil) {
        self.selectionHandler = selectionHandler
        self.model = model; state = ClipboardPanelState(service: model.clipboard)
        super.init(); panel.delegate = self
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.titlebarSeparatorStyle = .none
        panel.animationBehavior = .none
        model.$page.sink { [weak self] page in self?.updateKeyMonitor(page: page) }.store(in: &observations)
        model.clipboardPanel.$layout.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self = self, self.showing else { return }; self.resize()
        }.store(in: &observations)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self = self, self.showing else { return }; self.resize()
            }.store(in: &observations)
    }
    var isShown: Bool { showing }
    func toggle(snippets: Bool = false) {
        if showing && state.snippets == snippets { dismissPanel(); return }
        pendingHide?.cancel(); pendingHide = nil; panel.ignoresMouseEvents = false
        model.clipboard.hideQueueProgress()
        if !showing {
            target = AppFocus.shared.captureFrontmost()
            presentationScreenID = currentScreen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        }
        state.reset(snippets: snippets); showing = true
        let view = NSHostingView(rootView: content())
        panel.contentView = view
        resize(); panel.makeKeyAndOrderFront(nil)
        ClipboardMotion.slide(view, entering: true)
        // Start with record shortcuts; search is entered by clicking its field or pressing Command-F.
        panel.makeFirstResponder(nil); state.searchFocused = false
        // A nonactivating panel can accept keys over full-screen apps without switching Spaces.
        updateKeyMonitor(page: model.page)
    }
    private func updateKeyMonitor(page: ToolPage) {
        if !showing && page != .clipboard {
            if let monitor = eventMonitor { NSEvent.removeMonitor(monitor); eventMonitor = nil }
        } else if eventMonitor == nil {
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }
    }
    private var currentScreen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens.first
    }
    private func resize() {
        let horizontal = model.clipboardPanel.layout == .horizontal
        panel.isMovableByWindowBackground = !horizontal
        if horizontal {
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber) == presentationScreenID }
                ?? currentScreen
            presentationScreenID = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1100, height: 800)
            panel.setFrame(ClipboardPanelRules.bottomPanelFrame(visible: visible), display: true)
        } else {
            let anchor = showing && panel.isVisible ? NSPoint(x: panel.frame.midX, y: panel.frame.midY) : NSEvent.mouseLocation
            panel.place(size: NSSize(width: 530, height: 670), anchor: anchor)
        }
    }
    func content() -> ClipboardFloatingView {
        ClipboardFloatingView(state: state, service: model.clipboard, preferences: model.clipboardPanel,
                              shortcut: model.shortcuts.display("clipboard.next"),
                              pasteNext: { [weak self] in
                                  guard let self else { return }
                                  self.close()
                                  self.model.clipboard.pasteNext(to: self.target)
                              },
                              use: { [weak self] entry, paste, plain in self?.use(entry, paste: paste, plain: plain) },
                              clickRecord: { [weak self] entry, paste in self?.clickRecord(entry, paste: paste) },
                              pinSelectedImage: { [weak self] id in self?.pinSelectedImage(id) },
                              close: { [weak self] in self?.dismissPanel() },
                              manage: { [weak self] in
                                  guard let self else { return }
                                  let snippets = self.state.snippets
                                  self.close()
                                  self.model.clipboard.showingSnippets = snippets
                                  self.model.navigate(.clipboard)
                              },
                              guide: { [weak self] in self?.close(); self?.model.showShortcutSettings?(.clipboard) },
                              showRules: { [weak self] in self?.close(); self?.model.showHistoryRules() })
    }
    private func dismissPanel(returnFocus: Bool = true) {
        close(returnFocus: returnFocus, animated: true)
        if !state.snippets && model.clipboard.stackCount > 0 { model.clipboard.showQueueProgress() }
    }
    func close(returnFocus: Bool = false, animated: Bool = false) {
        guard !closing else { return }; closing = true; showing = false
        updateKeyMonitor(page: model.page)
        state.searchFocused = false
        pendingHide?.cancel(); pendingHide = nil
        if animated, panel.isVisible, let view = panel.contentView,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.ignoresMouseEvents = true
            ClipboardMotion.slide(view, entering: false)
            let hide = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
            pendingHide = hide
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: hide)
        } else { panel.orderOut(nil) }
        if returnFocus, let target = target, !target.isTerminated { target.activate(options: .activateIgnoringOtherApps) }
        closing = false
    }
    func windowDidResignKey(_ notification: Notification) { if showing && !closing { dismissPanel(returnFocus: false) } }
    func windowWillClose(_ notification: Notification) { close() }
    func performSelection(_ action: String) {
        guard showing else { toggle(); return }
        guard let entry = state.selected else { return }
        switch action {
        case "copy": use(entry, paste: false)
        case "paste": use(entry, paste: true)
        case "plainCopy": use(entry, paste: false, plain: true)
        case "plainPaste": use(entry, paste: true, plain: true)
        case "pin": if !state.snippets { model.clipboard.pin(entry) }
        case "queue": if !state.snippets { model.clipboard.enqueue(entry) }
        case "delete": if !state.snippets { model.clipboard.delete(entry); state.reconcile() }
        case "group": if !state.snippets { close(); model.navigate(.clipboard); model.clipboard.assignGroup(entry) }
        default: break
        }
    }
    func clickRecord(_ entry: ClipEntry, paste: Bool) {
        state.searchFocused = false; panel.makeFirstResponder(nil); state.select(entry.id, reveal: false)
        use(entry, paste: paste, keepOpen: !paste)
    }
    func use(_ entry: ClipEntry, paste: Bool, plain: Bool = false, keepOpen: Bool = false) {
        if let selectionHandler = selectionHandler { selectionHandler(entry, paste, plain); return }
        if paste && !Permissions.requireEventPosting() {
            state.feedback = "直接粘贴需要辅助功能权限；也可点「复制」后在目标应用按 ⌘V。"
            return
        }
        if paste && (target == nil || target?.isTerminated == true || target?.processIdentifier == ProcessInfo.processInfo.processIdentifier) {
            state.feedback = "请先切到目标输入框，再用快捷键打开面板；当前仍可复制。"; return
        }
        let destination = target
        if paste { close() }
        let copied: Bool
        if state.snippets {
            guard let snippet = model.clipboard.snippets.first(where: { $0.id == entry.id }) else { return }
            copied = model.clipboard.useSnippet(snippet, paste: paste, target: destination, session: state.snippetSession)
        } else if paste {
            AppFocus.shared.paste(to: destination, prepare: { self.model.clipboard.copy(entry, plain: plain) })
            return
        } else {
            copied = model.clipboard.copy(entry, plain: plain)
        }
        if !paste && copied {
            if keepOpen { state.feedback = ""; state.copiedID = entry.id }
            else { close(returnFocus: true) }
        }
    }
    @discardableResult private func pinSelectedImage(_ id: UUID) -> Bool {
        guard showing, !state.snippets, state.selectedID == id, let content = panel.contentView,
              let entry = state.items.first(where: { $0.id == id && $0.kind == .image }) else { return false }
        let frame = ClipboardImageTarget.image(in: content, matching: { $0.id == id })?.frame ?? panel.frame
        _ = model.capture.pinClipboardImage(entry, from: frame)
        return true
    }
    func handle(_ event: NSEvent, mouseLocation: CGPoint? = nil) -> NSEvent? {
        guard let window = event.window ?? NSApp.keyWindow, window.isKeyWindow, window.attachedSheet == nil else { return event }
        let inPanel = showing && window === panel
        guard inPanel || (window.identifier == AppDelegate.mainWindowID && model.page == .clipboard) else { return event }
        let editor = window.firstResponder as? NSTextView
        let editing = editor?.isEditable == true
        let composing = editor?.hasMarkedText() == true
        if composing { return event }
        if event.isPlainSpace, !editing, !(inPanel && (state.searchFocused || state.snippets)),
           let content = window.contentView,
           let target = ClipboardImageTarget.image(in: content, at: mouseLocation ?? window.mouseLocationOutsideOfEventStream),
           let entry = (inPanel ? state.items : model.clipboard.visible).first(where: { $0.id == target.id && $0.kind == .image }) {
            guard !event.isARepeat else { return nil }
            if !inPanel { HistoryPreviewTarget.dismissCurrent() }
            _ = model.capture.pinClipboardImage(entry, from: target.frame)
            return nil
        }
        guard inPanel, !event.isARepeat else { return event }
        let chord = KeyChord(event: event)
        if chord.key == 53 {
            if editing { state.searchFocused = false; panel.makeFirstResponder(nil) }
            else { dismissPanel() }; return nil
        }
        if chord.key == 3 && chord.modifiers == 1 { state.searchFocused = true; return nil }
        if editing && [125, 126].contains(chord.key) && chord.modifiers == 0 {
            state.searchFocused = false; panel.makeFirstResponder(nil); return nil
        }
        if let index = ClipboardPanelRules.numberIndex(key: chord.key, modifiers: chord.modifiers, configured: model.clipboardPanel.numberModifier, editing: editing, composing: composing) {
            let items = state.items
            if items.indices.contains(index) { use(items[index], paste: model.clipboardPanel.quickUse == .paste) }
            return nil
        }
        if chord.key == 36 && (chord.modifiers == 0 || chord.modifiers == 2) {
            if let selected = state.selected { use(selected, paste: model.clipboardPanel.quickUse == .paste, plain: chord.modifiers == 2) }; return nil
        }
        if !editing {
            if chord == KeyChord(17, 1), !state.searchFocused, let id = state.selectedID, pinSelectedImage(id) { return nil }
            if [123,124,125,126].contains(chord.key) && chord.modifiers == 0 { state.move(chord.key == 123 || chord.key == 126 ? -1 : 1); return nil }
            if chord.key == 8 && (chord.modifiers == 1 || chord.modifiers == 3) {
                if let selected = state.selected { use(selected, paste: false, plain: chord.modifiers == 3) }; return nil
            }
            if chord.key == 35 && chord.modifiers == 1, let selected = state.selected, !state.snippets { model.clipboard.pin(selected); return nil }
        }
        return event
    }
    deinit { if let monitor = eventMonitor { NSEvent.removeMonitor(monitor) } }
}
