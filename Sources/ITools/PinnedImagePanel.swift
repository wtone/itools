import AppKit

final class PinnedImagePanel: NSPanel {
    private(set) var image: NSImage
    var listNumber = 0
    var listNote = ""
    let temporary: Bool
    var onClose: (() -> Void)?
    var choosePNGDestination: () -> URL? = {
        NSApp.activate(ignoringOtherApps: true)
        return Panels.save(name: "iTools-" + CaptureService.timestamp() + ".png", types: ["png"])
    }
    private let baseImage: NSImage
    private var marks: [Annotation]
    private let pasteboard: NSPasteboard
    private let picture = PinnedImageView()
    private var initialScale: CGFloat
    private var presentation: (frame: CGRect, opacity: CGFloat)?
    private var saveCopy: ((AnnotationDocument, Bool) -> Void)?
    private var entrance: (timer: Timer, frame: CGRect, imageRect: CGRect)?
    private var automaticFrame: CGRect?
    private var edgePresentation: (frame: CGRect, imageRect: CGRect, opacity: CGFloat)?
    private static let pinStyle: NSWindow.StyleMask = [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel]
    let edge = PinEdgeShelf()
    var isShelved: Bool { edgePresentation != nil }
    var isPresenting: Bool { entrance != nil }
    private var editor: ScrollingAnnotationWorkspace? { contentView as? ScrollingAnnotationWorkspace }
    override var canBecomeKey: Bool { isShelved || editor != nil || picture.imageText.hasSelection }

    init(image: NSImage, source: AnnotationDocument, pasteboard: NSPasteboard, sourceFrame: CGRect? = nil, temporary: Bool = false) {
        self.image = image
        self.temporary = temporary
        self.pasteboard = pasteboard
        // Keep a pin independent of the main editor while preserving its editable marks.
        baseImage = source.marks.isEmpty ? image : source.image ?? image
        marks = source.marks
        let size = image.size
        initialScale = min(1, 700 / max(size.width, size.height))
        super.init(contentRect: .zero, styleMask: Self.pinStyle, backing: .buffered, defer: false)
        level = .floating; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        picture.imageText.pasteboard = pasteboard
        picture.imageText.statusChanged = { [weak self] in self?.updateTitle() }
        picture.image = image
        picture.toolTip = "拖到屏幕左右边缘收纳 · 拖选文字可复制或翻译 · 右键提取文字 · 按住 ⌥ 拖动图片 · 滚轮缩放 · ⌘ 滚轮调透明度 · 双击重置"
        let menu = NSMenu()
        for (title, action, symbol) in [("复制", #selector(copyPin), "doc.on.doc"), ("编辑", #selector(editPin), "pencil.tip"),
                                        ("另存为 PNG…", #selector(savePin), "square.and.arrow.down"),
                                        ("提取文字", #selector(extractText), "text.viewfinder"), ("翻译", #selector(translateText), "character.bubble")] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        picture.menu = menu
        contentView = picture
        zoom(to: initialScale, around: nil, sourceFrame: sourceFrame)
        edge.attach(to: self)
    }

    // A pin may still be flying in or temporarily expanded for editing.
    private var restingFrame: CGRect { entrance?.frame ?? presentation?.frame ?? frame }
    var occupiedFrame: CGRect { entrance?.frame ?? frame }
    private static let minimumPicture = CGSize(width: 120, height: 62)

    func place(among pins: [PinnedImagePanel], over source: CGRect? = nil) {
        guard let display = screen else { return }
        // Hidden pins still own their slots. A collapsed tab no longer occupies its old picture area.
        let others = pins.filter { $0 !== self && !$0.isShelved }.map(\.restingFrame)
        let visible = display.visibleFrame.insetBy(dx: 6, dy: 6)
        var preferred = frame
        if let source {
            // Keep the practice pin over the sample so the lesson controls stay accessible.
            preferred.origin.x = min(visible.maxX - frame.width, max(visible.minX, source.midX - frame.width / 2))
            preferred.origin.y = min(visible.maxY - frame.height, max(visible.minY, source.midY - frame.height / 2))
        } else {
            preferred.origin = CGPoint(x: visible.minX, y: visible.maxY - frame.height)
            // A tab at the top left floats above the title bar and would cover the close button.
            if let tab = pins.first(where: { $0.edge.slot?.left == true && $0.frame.intersects(preferred) }),
               visible.maxX - tab.frame.maxX >= frame.width + 6 {
                preferred.origin.x = tab.frame.maxX + 6
            }
        }
        let target = Self.placement(for: preferred, within: visible, alongside: others,
                                    titleHeight: frame.height - contentRect(forFrameRect: frame).height)
        if target.size != frame.size {
            let content = contentRect(forFrameRect: target)
            // Double-click should return to the size first shown alongside the other pins.
            initialScale = min(initialScale, content.width / image.size.width, content.height / image.size.height)
            zoom(to: initialScale, around: nil)
        }
        setFrameOrigin(target.origin)
    }

    func preservePosition() { automaticFrame = nil }

    func resolveCover(by other: PinnedImagePanel, among pins: [PinnedImagePanel]) {
        guard !isShelved, !other.isShelved,
              restingFrame.contains(other.restingFrame) || other.restingFrame.contains(restingFrame) else { return }
        // A user may have moved a newer pin while the others were hidden.
        guard let movable = [self, other].first(where: { $0.editor == nil && $0.automaticFrame == $0.restingFrame }) else { return }
        movable.finishEntrance()
        movable.place(among: pins)
        movable.automaticFrame = movable.frame
    }

    static func placement(for frame: CGRect, within visible: CGRect, alongside others: [CGRect], titleHeight: CGFloat) -> CGRect {
        let pins = others.filter { visible.contains(CGPoint(x: $0.midX, y: $0.midY)) }
        guard !pins.isEmpty else { return frame }
        if pins.count >= 3 {
            return CGRect(origin: cascadeOrigin(for: frame, within: visible, alongside: pins), size: frame.size)
        }

        // Keep all four strips around each pin so a wide or tall image can span the entire free side.
        var best: CGRect?
        var bestScale: CGFloat = 0
        func distance(_ rect: CGRect) -> (CGFloat, CGFloat) {
            (abs(rect.midY - frame.midY), abs(rect.midX - frame.midX))
        }
        for gap: CGFloat in [12, 0] {
            var spaces = [visible]
            for pin in pins {
                let occupied = pin.insetBy(dx: -gap, dy: -gap)
                spaces = spaces.flatMap { room -> [CGRect] in
                    let cut = room.intersection(occupied)
                    if cut.isEmpty { return [room] }
                    return [
                        room.divided(atDistance: cut.maxX - room.minX, from: .minXEdge).remainder,
                        room.divided(atDistance: room.maxX - cut.minX, from: .maxXEdge).remainder,
                        room.divided(atDistance: cut.maxY - room.minY, from: .minYEdge).remainder,
                        room.divided(atDistance: room.maxY - cut.minY, from: .maxYEdge).remainder
                    ]
                }
            }
            // Drop the gutter only if it restores full size or no usable space was found.
            let allowScaling = best == nil
            for room in spaces where room.width >= minimumPicture.width && room.height >= minimumPicture.height + titleHeight {
                let scale = min(1, room.width / frame.width, (room.height - titleHeight) / (frame.height - titleHeight))
                guard scale >= bestScale, allowScaling || scale == 1 else { continue }
                let width = scale == 1 ? frame.width : max(minimumPicture.width, floor(frame.width * scale))
                let height = scale == 1 ? frame.height : max(minimumPicture.height, floor((frame.height - titleHeight) * scale)) + titleHeight
                let candidate = CGRect(x: max(room.minX, min(room.maxX - width, frame.minX)),
                                       y: max(room.minY, min(room.maxY - height, frame.maxY - height)),
                                       width: width, height: height)
                if let best, scale == bestScale, distance(best) <= distance(candidate) { continue }
                best = candidate
                bestScale = scale
            }
            if bestScale == 1 { break }
        }
        if let best { return best }

        // Even the minimum window cannot fit beside the existing pins.
        let corners = [visible.minX, visible.maxX - frame.width].flatMap { x in
            [visible.minY, visible.maxY - frame.height].map { y in CGRect(origin: CGPoint(x: x, y: y), size: frame.size) }
        }
        func overlap(_ candidate: CGRect) -> CGFloat {
            pins.reduce(0) { sum, pin in
                let shared = candidate.intersection(pin)
                return sum + shared.width * shared.height
            }
        }
        return corners.min { overlap($0) < overlap($1) } ?? frame
    }

    private static func cascadeOrigin(for frame: CGRect, within visible: CGRect, alongside pins: [CGRect]) -> CGPoint {
        let step: CGFloat = 28
        var fallback = frame.origin
        var bestGap: CGFloat = 0
        for pin in pins.reversed() {
            for (dx, dy) in [(step, -step), (-step, -step), (step, step), (-step, step)] {
                let x = min(visible.maxX - frame.width, max(visible.minX, pin.minX + dx))
                let top = max(visible.minY + frame.height, min(visible.maxY, pin.maxY + dy))
                let gap = pins.lazy.map { max(abs($0.minX - x), abs($0.maxY - top)) }.min() ?? 0
                let origin = CGPoint(x: x, y: top - frame.height)
                if gap >= step { return origin }
                if gap > bestGap { fallback = origin; bestGap = gap }
            }
        }
        return fallback
    }

    func present(from source: CGRect?) {
        automaticFrame = frame
        animationBehavior = .none
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { orderFrontRegardless(); return }
        let target = frame
        let content = contentRect(forFrameRect: target)
        let origin = source ?? content.insetBy(dx: content.width * 0.08, dy: content.height * 0.08)
        let scale = min(origin.width / content.width, origin.height / content.height)
        let size = CGSize(width: max(100, content.width * scale), height: max(48, content.height * scale))
        let start = frameRect(forContentRect: CGRect(x: origin.midX - size.width / 2, y: origin.midY - size.height / 2,
                                                     width: size.width, height: size.height))
        let began = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = (ProcessInfo.processInfo.systemUptime - began) / 0.22
            guard t < 1 else { self.finishEntrance(); return }
            let progress = 1 - pow(1 - t, 3)
            func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
            self.alphaValue = blend(0.35, 1)
            self.setFrame(CGRect(x: blend(start.minX, target.minX), y: blend(start.minY, target.minY),
                                 width: blend(start.width, target.width), height: blend(start.height, target.height)), display: true)
        }
        entrance = (timer, target, picture.imageRect)
        alphaValue = 0.35
        setFrame(start, display: false)
        orderFrontRegardless()
        RunLoop.main.add(timer, forMode: .common)
    }

    private func finishEntrance() {
        guard let entrance else { return }
        entrance.timer.invalidate()
        self.entrance = nil
        setFrame(entrance.frame, display: false)
        picture.position(entrance.imageRect)
        alphaValue = 1
    }

    @objc private func extractText() { picture.imageText.showText(translate: false) }
    @objc private func translateText() { picture.imageText.showText(translate: true) }

    @objc private func copyPin() {
        CaptureService.copyImage(image, to: pasteboard)
    }

    @objc private func savePin() {
        guard let url = choosePNGDestination() else { return }
        NoticeCenter.shared.perform {
            guard let data = image.png else { throw UserFacingError("无法生成贴图 PNG，请重试。") }
            try data.write(to: url, options: .atomic)
            NoticeCenter.shared.success("贴图已另存为 PNG")
        }
    }

    func editCopy(recovering: AnnotationDocument? = nil, _ save: @escaping (AnnotationDocument, Bool) -> Void) {
        saveCopy = save
        startEditing(recovering: recovering)
    }

    @objc private func editPin() { startEditing() }

    private func startEditing(recovering: AnnotationDocument? = nil) {
        guard presentation == nil, let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let width = min(visible.width - 48, max(min(420, image.size.width * 3), image.size.width / backingScaleFactor))
        let scale = image.size.width / width
        let draft = recovering ?? AnnotationDocument()
        if recovering == nil {
            draft.image = baseImage
            draft.marks = marks
            draft.lineWidth = max(1, 3 * scale)
        }
        presentation = (frame, alphaValue)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        contentView = nil
        styleMask.remove(.resizable)
        let available = contentRect(forFrameRect: visible)
        let size = CGSize(width: min(available.width, max(CaptureStyle.toolbarSize.width + 24, ceil(width) + 48)),
                          height: min(available.height, max(260, ceil(image.size.height / scale) + CaptureStyle.toolbarSize.height + 56)))
        var rect = frameRect(forContentRect: CGRect(origin: .zero, size: size))
        rect.origin.x = min(visible.maxX - rect.width, max(visible.minX, floor(center.x - rect.width / 2)))
        rect.origin.y = min(visible.maxY - rect.height, max(visible.minY, floor(center.y - rect.height / 2)))
        let mode: ScrollingAnnotationWorkspace.Mode
        if recovering != nil {
            mode = .recovery(copy: { [weak self] in self?.copyDraft() })
            title = "截图未保存 · 请另存或复制，关闭将放弃这张截图"
        } else if saveCopy != nil {
            mode = .result(pin: { [weak self] in self?.finishEditing(pin: true) })
            title = "补标注 · 保存为副本"
        } else {
            mode = .pinned(completeAndCopy: { [weak self] in self?.finishEditing(copy: true) })
            title = "编辑贴图"
        }
        let workspace = ScrollingAnnotationWorkspace(frame: CGRect(origin: .zero, size: size), document: draft, pixelScale: scale,
            mode: mode,
            complete: { [weak self] in self?.finishEditing() }, cancel: { [weak self] in self?.restorePin() })
        workspace.canvas.imageText.pasteboard = pasteboard
        alphaValue = 1
        setFrame(rect, display: false)
        contentView = workspace
        acceptsMouseMovedEvents = true
        makeKeyAndOrderFront(nil)
        makeFirstResponder(workspace.canvas)
    }

    func copyDraft() {
        guard let canvas = editor?.canvas else { return }
        canvas.commitInlineTextEditing()
        CaptureService.copyImage(canvas.document.render(), to: pasteboard)
    }

    private func finishEditing(copy: Bool = false, pin: Bool = false) {
        guard let canvas = editor?.canvas else { return }
        canvas.commitInlineTextEditing()
        if let saveCopy { saveCopy(canvas.document, pin); return }
        if canvas.document.marks != marks {
            guard let result = canvas.document.render() else {
                NoticeCenter.shared.report(UserFacingError("无法更新贴图，请重试。")); return
            }
            marks = canvas.document.marks
            image = result
            picture.image = result
        }
        restorePin()
        if copy { copyPin() }
    }

    private func restorePin() {
        if saveCopy != nil { close(); return }
        guard let saved = presentation else { return }
        presentation = nil
        orderOut(nil)
        contentView = nil
        styleMask.insert(.resizable)
        setFrame(saved.frame, display: false)
        contentView = picture
        picture.needsDisplay = true
        alphaValue = saved.opacity
        acceptsMouseMovedEvents = false
        updateTitle()
        orderFrontRegardless()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let document = editor?.canvas.document, document.editingTextID == nil,
           event.modifierFlags.intersection([.command, .control, .option]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            if event.modifierFlags.contains(.shift) { document.redo() } else { document.undo() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if isPresenting && [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown].contains(event.type) { finishEntrance() }
        if isShelved {
            if !edge.handleKey(event) { super.sendEvent(event) }
            return
        }
        if let editor = editor {
            if event.type == .keyDown, editor.canvas.document.editingTextID == nil {
                if editor.canvas.onSpacePin != nil, event.isCapturePinShortcut {
                    if !event.isARepeat { finishEditing(pin: true) }
                    return
                }
                if event.keyCode == 53 {
                    if !editor.canvas.imageText.dismiss() { restorePin() }
                    return
                }
                if event.keyCode == 36 || event.keyCode == 76 { finishEditing(); return }
            }
        } else if event.type == .scrollWheel { scrollWheel(with: event); return }
        super.sendEvent(event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !isShelved else { return }
        guard editor == nil else { super.scrollWheel(with: event); return }
        let steps = max(-4, min(4, event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? 16 : 1)))
        guard steps != 0 else { return }
        if event.modifierFlags.contains(.command) {
            alphaValue = min(1, max(0.15, alphaValue + steps * 0.05))
            updateTitle()
        } else {
            let point = picture.convert(event.locationInWindow, from: nil)
            let scale = picture.imageRect.width / image.size.width
            let minimum = min(initialScale, 60 / max(image.size.width, image.size.height))
            zoom(to: min(8, max(minimum, scale * pow(1.12, steps))), around: picture.bounds.contains(point) ? point : nil)
        }
    }

    func resetView() {
        alphaValue = 1
        zoom(to: initialScale, around: nil)
    }

    private func zoom(to scale: CGFloat, around point: CGPoint?, sourceFrame: CGRect? = nil) {
        let location = sourceFrame.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let display = (picture.imageRect.isEmpty ? NSScreen.screens.first { $0.frame.contains(location) } : screen) ?? NSScreen.main
        guard let visible = display?.visibleFrame.insetBy(dx: 6, dy: 6) else { return }
        let old = picture.imageRect
        let anchor = point ?? CGPoint(x: picture.bounds.midX, y: picture.bounds.midY)
        let focus = old.isEmpty ? CGPoint(x: visible.midX, y: visible.midY) : convertPoint(toScreen: anchor)
        let fraction = old.isEmpty ? CGPoint(x: 0.5, y: 0.5) :
            CGPoint(x: (anchor.x - old.minX) / old.width, y: (anchor.y - old.minY) / old.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let limit = contentRect(forFrameRect: visible)
        let width = min(limit.width, max(Self.minimumPicture.width, size.width))
        let height = min(limit.height, max(Self.minimumPicture.height, size.height))
        var rect = frameRect(forContentRect: CGRect(x: focus.x - width * fraction.x, y: focus.y - height * fraction.y,
                                                   width: width, height: height))
        rect.origin.x = min(visible.maxX - rect.width, max(visible.minX, rect.minX))
        rect.origin.y = min(visible.maxY - rect.height, max(visible.minY, rect.minY))
        setFrame(rect, display: true)
        let local = convertPoint(fromScreen: focus)
        picture.position(CGRect(x: local.x - fraction.x * size.width, y: local.y - fraction.y * size.height,
                                width: size.width, height: size.height))
        updateTitle()
    }

    fileprivate func updateTitle() {
        guard !isShelved else { return }
        let status = picture.imageText.recognizing ? " · 正在识别文字…" : ""
        let name = temporary ? "仅贴图" : "贴图"
        title = "\(name) \(Int((picture.imageRect.width / image.size.width * 100).rounded()))% · 不透明度 \(Int((alphaValue * 100).rounded()))%" + status
    }

    var canShelve: Bool { !isShelved && isVisible && !isPresenting && contentView === picture && !inLiveResize }

    func shelve(as tab: NSButton, at target: CGRect) {
        preservePosition()
        edgePresentation = (frame, picture.imageRect, alphaValue)
        picture.imageText.dismiss()
        contentView = nil
        styleMask = [.nonactivatingPanel]
        title = temporary ? "仅贴图" : "贴图"
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        isMovable = false
        alphaValue = 1
        isOpaque = false
        backgroundColor = .clear
        setFrame(target, display: false)
        contentView = tab
    }

    func unshelve(in visible: CGRect, left: Bool) {
        guard let state = edgePresentation else { return }
        edgePresentation = nil
        let center = frame.midY
        contentView = nil
        styleMask = Self.pinStyle
        level = .floating
        isMovable = true
        backgroundColor = .windowBackgroundColor
        isOpaque = true
        alphaValue = state.opacity
        let width = min(state.frame.width, visible.width), height = min(state.frame.height, visible.height)
        let origin = CGPoint(x: left ? visible.minX : visible.maxX - width,
                             y: max(visible.minY, min(visible.maxY - height, center - height / 2)))
        setFrame(CGRect(origin: origin, size: CGSize(width: width, height: height)), display: false)
        contentView = picture
        picture.position(state.imageRect)
        updateTitle()
    }

    override func orderOut(_ sender: Any?) {
        edge.cancelInteraction()
        super.orderOut(sender)
    }

    override func close() {
        listNote = ""
        edge.cancelInteraction()
        finishEntrance()
        super.close()
        onClose?()
    }
}

private final class PinnedImageView: NSView {
    let imageText = CaptureTextOverlay()
    var image: NSImage? { didSet { imageText.invalidate() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageText.autoresizingMask = [.width, .height]
        imageText.imageFrame = { [weak self] in self?.imageRect ?? .zero }
        imageText.renderImage = { [weak self] in self?.image }
        addSubview(imageText)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func resetCursorRects() {
        for line in imageText.lines {
            let rect = imageText.rect(line.rect)
            if rect.intersects(bounds) { addCursorRect(rect.intersection(bounds), cursor: .iBeam) }
        }
    }
    private(set) var imageRect = CGRect.zero
    private var dragOrigin = CGPoint.zero
    private var initial: CGRect?

    func position(_ rect: CGRect) {
        func origin(_ value: CGFloat, _ room: CGFloat) -> CGFloat {
            room >= 0 ? room / 2 : max(room, min(0, value))
        }
        imageRect = CGRect(x: origin(rect.minX, bounds.width - rect.width), y: origin(rect.minY, bounds.height - rect.height),
                           width: rect.width, height: rect.height)
        imageText.hideActions()
        imageText.needsDisplay = true
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) { image?.draw(in: imageRect) }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let size = image?.size, inLiveResize || (window as? PinnedImagePanel)?.isPresenting == true else { return }
        let fit = min(newSize.width / size.width, newSize.height / size.height)
        position(CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit))
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        (window as? PinnedImagePanel)?.updateTitle()
    }
    override func mouseDown(with event: NSEvent) {
        initial = nil
        if event.clickCount == 2 { imageText.dismiss(); (window as? PinnedImagePanel)?.resetView(); return }
        if imageText.begin(event) { return }
        if imageRect.width <= bounds.width + 1 && imageRect.height <= bounds.height + 1 {
            (window as? PinnedImagePanel)?.edge.beginMove(at: NSEvent.mouseLocation)
            window?.performDrag(with: event); return
        }
        dragOrigin = event.locationInWindow; initial = imageRect
    }
    override func mouseUp(with event: NSEvent) {
        initial = nil
        if !imageText.drag(event, finished: true) { super.mouseUp(with: event) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard !imageText.drag(event), let initial else { return }
        let p = event.locationInWindow
        position(initial.offsetBy(dx: p.x - dragOrigin.x, dy: p.y - dragOrigin.y))
    }
}
