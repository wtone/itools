import AppKit
import SwiftUI
import Combine
import IToolsCore

enum CaptureDisposition { case saveAndCopy, pin, temporaryPin, recognitionOnly }

/// Region screenshots freeze every display before creating any mask or editing control.
/// The original pixels remain available until completion, so selection changes are lossless.
struct RegionCaptureResult {
    let document: AnnotationDocument
    let disposition: CaptureDisposition
    let frame: CGRect
    var scrollingFrames: Int?
}

private final class ScrollHint: ObservableObject {
    @Published var message = ""
}

final class RegionCaptureController {
    private(set) static weak var active: RegionCaptureController?
    private(set) var windows: [SelectionWindow] = []
    private var completion: ((RegionCaptureResult?) -> Void)?
    private var allowScrolling = true
    private(set) var scrollingController: ScrollingCaptureController?
    private var hiddenWindows: [NSWindow] = []
    private var previousApp: NSRunningApplication?
    private var screenObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var pending: DispatchWorkItem?
    private var activeView: RegionCaptureWorkspace?
    private var targetWindows: [ScrollingCaptureController.CaptureWindowTarget] = []

    func begin(delay: Int = 0, allowScrolling: Bool = true, completion: @escaping (RegionCaptureResult?) -> Void) {
        self.allowScrolling = allowScrolling
        guard self.completion == nil, Self.active == nil, !RegionSelector.shared.isSelecting else { completion(nil); return }
        Self.active = self
        self.completion = completion
        let app = NSWorkspace.shared.frontmostApplication
        previousApp = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? AppFocus.shared.captureFrontmost() : app
        let contentWindows = NSApp.windows.filter { $0.identifier == AppDelegate.mainWindowID || $0 is PinnedImagePanel || $0.canBecomeKey || $0.canBecomeMain }
        hiddenWindows = contentWindows.filter { $0.isVisible && $0.parent == nil }
        contentWindows.forEach { $0.orderOut(nil) }
        previousApp?.activate(options: [])
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.completion != nil else { return }
            self.pending = nil
            do {
                let displays = NSScreen.screens.compactMap(\.captureGeometry)
                guard !displays.isEmpty else { throw UserFacingError("没有可用显示器。") }
                // No overlay exists yet; capture native pixels, including Retina backing pixels.
                let snapshots = try displays.map { display -> CGImage in
                    guard let image = CGDisplayCreateImage(display.id) else {
                        throw UserFacingError("无法读取屏幕，请检查屏幕录制权限后重试。")
                    }
                    return image
                }
                self.install(displays: displays, snapshots: snapshots)
            } catch { self.finish(nil); NoticeCenter.shared.report(error) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(max(0, delay)) + 0.25, execute: work)
    }

    private func install(displays: [CaptureDisplayGeometry], snapshots: [CGImage]) {
        // Window picking follows the same frozen desktop, rather than querying on every mouse move.
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        targetWindows = ScrollingCaptureController.visibleTargetWindows()
        let picker = Permissions.accessibility ? CaptureControlPicker(windows: targetWindows, primaryTop: primaryTop) : nil
        let windowRects = targetWindows.map { target in
            CGRect(x: target.bounds.minX, y: primaryTop - target.bounds.maxY, width: target.bounds.width, height: target.bounds.height)
        }
        windows = Self.makeWindows(displays: displays, snapshots: snapshots, allowScrolling: allowScrolling)
        for window in windows {
            guard let view = window.contentView as? RegionCaptureWorkspace else { continue }
            view.controlPicker = picker
            view.windowCandidates = windowRects.compactMap { view.display.localPoints(fromGlobal: $0) }
            view.onActivate = { [weak self, weak view] in
                guard let self = self, let view = view else { return }
                self.activeView = view
                for other in self.windows.compactMap({ $0.contentView as? RegionCaptureWorkspace }) {
                    other.isActive = other === view
                }
            }
            view.onComplete = { [weak self, weak view] disposition in
                guard let self = self, let view = view else { return }
                guard self.scrollingController == nil, let result = view.selectedDocument(), let selection = view.selection else { return }
                self.finish(RegionCaptureResult(document: result, disposition: disposition,
                    frame: selection.offsetBy(dx: view.display.frame.minX, dy: view.display.frame.minY)))
            }
            view.onScroll = { [weak self, weak view] id, pixels, document, disposition, wheel in
                guard let self, let view, self.completion != nil, self.scrollingController == nil,
                      let frame = view.display.globalPoints(from: pixels) else { return }
                let rect = CaptureDisplayGeometry.quartzRect(fromGlobal: frame, primaryTop: primaryTop)
                let center = CGPoint(x: rect.midX, y: rect.midY)
                guard let target = self.targetWindows.first(where: { $0.bounds.contains(center) }),
                      ScrollingCaptureController.unobstructed(target, in: rect, windows: self.targetWindows),
                      ScrollingCaptureController.unobstructed(target, in: rect, windows: ScrollingCaptureController.visibleTargetWindows()) else {
                    view.scrollHint.message = "请在同一个未被遮挡的窗口内框选"
                    return
                }
                let capture = ScrollingCaptureController(document: document, disposition: disposition)
                self.scrollingController = capture
                capture.onReturnToSelection = { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.scrollingController = nil
                    self.windows.forEach { $0.orderFrontRegardless() }
                    NSApp.activate(ignoringOtherApps: true)
                    view.window?.makeKeyAndOrderFront(nil)
                    view.window?.makeFirstResponder(view.canvas)
                }
                capture.selectExisting(displayID: id, pixels: pixels, preferredTarget: target, initialWheel: wheel,
                    releaseSelection: { [weak self] in
                        // Keep the frozen desktop and its original edit history until the user finishes.
                        self?.windows.forEach { $0.orderOut(nil) }
                    }) { [weak self] output in
                        guard let self else { return }
                        self.scrollingController = nil
                        self.finish(output.map { RegionCaptureResult(document: $0.document, disposition: $0.disposition,
                                                                      frame: frame, scrollingFrames: $0.frames) })
                    }
            }
            view.onCancel = { [weak self] in self?.cancel() }
        }
        windows.forEach { $0.orderFrontRegardless() }
        let focused = windows.first { $0.frame.contains(NSEvent.mouseLocation) } ?? windows.first
        NSApp.activate(ignoringOtherApps: true)
        focused?.makeKeyAndOrderFront(nil)
        if let view = focused?.contentView as? RegionCaptureWorkspace { focused?.makeFirstResponder(view) }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            if self?.scrollingController == nil { self?.cancel() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self, self.scrollingController == nil else { return event }
            if event.type == .keyUp {
                guard event.keyCode == 49 else { return event }
                let views = self.windows.compactMap { $0.contentView as? RegionCaptureWorkspace }
                for view in views where view.window !== event.window { view.spaceAction = nil }
                return views.first(where: { $0.window === event.window })?.handleCaptureShortcut(event) == true ? nil : event
            }
            guard self.windows.contains(where: { $0 === event.window }),
                  let view = event.window?.contentView as? RegionCaptureWorkspace else { return event }
            // Native text input owns composition, Return and Esc while it is editing.
            if view.document.editingTextID != nil { return event }
            if event.keyCode == 53 {
                if !event.isARepeat && !view.canvas.imageText.dismiss() { self.cancel() }
                return nil
            }
            return view.handleCaptureShortcut(event) ? nil : event
        }
    }

    static func makeWindows(displays: [CaptureDisplayGeometry], snapshots: [CGImage], allowScrolling: Bool = true) -> [SelectionWindow] {
        guard displays.count == snapshots.count else { return [] }
        return zip(displays, snapshots).enumerated().map { index, pair in
            let (display, snapshot) = pair
            let window = SelectionWindow(contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = .screenSaver; window.isOpaque = false; window.backgroundColor = .clear
            window.hasShadow = false; window.isReleasedWhenClosed = false; window.sharingType = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.acceptsMouseMovedEvents = true
            window.title = "区域截图工作区"
            let view = RegionCaptureWorkspace(display: display, snapshot: snapshot, allowScrolling: allowScrolling, screenNumber: index + 1)
            window.contentView = view; window.makeFirstResponder(view)
            return window
        }
    }

    func pinSelection(as disposition: CaptureDisposition = .pin) {
        if let scrollingController { scrollingController.pinSelection(as: disposition) }
        else { activeView?.pinSelection(as: disposition) }
    }
    func cancel() {
        if let scrollingController { scrollingController.cancel() }
        else { finish(nil) }
    }
    static func windowsToRestore(_ windows: [NSWindow], cancelled: Bool) -> [NSWindow] {
        windows.filter { cancelled || $0.identifier != AppDelegate.mainWindowID }
    }
    private func finish(_ result: RegionCaptureResult?) {
        guard let callback = completion else { return }
        completion = nil; pending?.cancel(); pending = nil
        if Self.active === self { Self.active = nil }
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }; keyMonitor = nil
        if let observer = screenObserver { NotificationCenter.default.removeObserver(observer) }; screenObserver = nil
        releaseSelectionWindows()
        let restore = Self.windowsToRestore(hiddenWindows, cancelled: result == nil)
        restore.forEach { $0.orderFront(nil) }
        if restore.contains(where: \.canBecomeMain) { NSApp.activate(ignoringOtherApps: true) }
        else { previousApp?.activate(options: []) }
        hiddenWindows.removeAll(); previousApp = nil; targetWindows.removeAll()
        callback(result)
    }
    private func releaseSelectionWindows() {
        windows.forEach { ($0.contentView as? RegionCaptureWorkspace)?.document.commitTextEditing(); $0.close() }
        windows.removeAll(); activeView = nil
    }
    deinit {
        pending?.cancel()
        if let monitor = keyMonitor { NSEvent.removeMonitor(monitor) }
        if let observer = screenObserver { NotificationCenter.default.removeObserver(observer) }
        windows.forEach { $0.close() }
    }
}

/// Full-display frozen background, adjustable boundary and an annotation canvas clipped to it.
final class RegionCaptureWorkspace: NSView {
    let display: CaptureDisplayGeometry
    let document: AnnotationDocument
    let snapshot: CGImage
    let canvas: RegionAnnotationCanvas
    var onActivate: (() -> Void)?
    var onComplete: ((CaptureDisposition) -> Void)?
    var onCancel: (() -> Void)?
    var onScroll: ((CGDirectDisplayID, CGRect, AnnotationDocument, CaptureDisposition, CGEvent?) -> Void)?
    fileprivate let scrollHint = ScrollHint()
    let allowScrolling: Bool
    var isActive = true {
        didSet {
            refreshSelection()
            if isActive != oldValue { canvas.imageText.invalidate() }
        }
    }
    fileprivate enum SpaceAction { case pin, move }
    fileprivate var spaceAction: SpaceAction?
    var spaceToMove: Bool { spaceAction != nil }
    var windowPickMode = false {
        didSet {
            clearHover()
            windowIndex = windowPickMode ? pickableWindows.indices.first : nil
        }
    }
    var controlPicker: CaptureControlPicker?
    private static let lookupQueue = DispatchQueue(label: "app.itools.capture-controls", qos: .userInitiated)
    private var lookup: DispatchWorkItem?
    private var hoverSequence = 0
    private(set) var hoveredControl: CGRect?
    private var clickCandidate: CGRect?
    var windowCandidates: [CGRect] = [] {
        didSet {
            pickableWindows = windowCandidates.filter {
                let rect = pixels($0).integral
                return rect.width >= 8 && rect.height >= 8
            }
        }
    }
    private let screenNumber: Int
    private var pickableWindows: [CGRect] = []
    private var windowIndex: Int?
    private var hoveredWindow: CGRect? {
        guard let windowIndex, pickableWindows.indices.contains(windowIndex) else { return nil }
        return pickableWindows[windowIndex]
    }
    private let chrome = RegionCaptureChrome(frame: .zero)
    private var lastPromptSelection: CGRect?
    private(set) var scrollPrompt: NSView?
    private var wheelDistance: CGFloat = 0
    private var lastWheelTime: TimeInterval = 0
    private var toolbar: NSView!
    private var subscription: AnyCancellable?
    private var tracking: NSTrackingArea?
    private var dragStart: CGPoint?
    private var initialSelection: CGRect?
    private var resizeHandle: Int?
    private var drawingSelection = false
    private var selectionChanged = false

    var selection: CGRect? {
        document.captureRegion.map { CGRect(x: $0.minX / pixelScaleX, y: $0.minY / pixelScaleY,
                                            width: $0.width / pixelScaleX, height: $0.height / pixelScaleY) }
    }
    private var pixelScaleX: CGFloat { CGFloat(snapshot.width) / display.frame.width }
    private var pixelScaleY: CGFloat { CGFloat(snapshot.height) / display.frame.height }
    private func pixels(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX * pixelScaleX, y: rect.minY * pixelScaleY,
               width: rect.width * pixelScaleX, height: rect.height * pixelScaleY)
    }

    init(display: CaptureDisplayGeometry, snapshot: CGImage, allowScrolling: Bool = true, screenNumber: Int = 1) {
        self.screenNumber = screenNumber
        self.display = display; self.snapshot = snapshot; self.allowScrolling = allowScrolling
        let image = NSImage(cgImage: snapshot, size: NSSize(width: snapshot.width, height: snapshot.height))
        let document = AnnotationDocument(image: image)
        let captureScale = CGFloat(snapshot.width) / display.frame.width
        document.tool = .select; document.lineWidth = Double(captureScale * 3)
        self.document = document; canvas = RegionAnnotationCanvas(document: document)
        super.init(frame: CGRect(origin: .zero, size: display.frame.size))
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("区域截图工作区")
        setAccessibilityHelp("空格选窗口，方向键切换，回车建立选区，再按回车完成。Esc 取消。")
        updateSelectionAccessibility()
        canvas.imageText.imageFrame = { [weak self] in self?.canvas.bounds ?? .zero }
        canvas.imageText.renderImage = { [weak self] in self?.selectedDocument()?.imageForRecognition() }
        let prepareText = canvas.imageText.prepare
        canvas.imageText.prepare = { [weak self] in self?.hideScrollPrompt(); prepareText() }
        canvas.workspace = self; canvas.wantsLayer = true; canvas.layer?.masksToBounds = true
        canvas.setAccessibilityLabel("选区内标注编辑"); canvas.isHidden = true; addSubview(canvas)
        chrome.workspace = self; chrome.frame = bounds; chrome.autoresizingMask = [.width, .height]; addSubview(chrome)
        let host = NSHostingView(rootView: RegionCaptureToolbar(document: document, scrollHint: scrollHint, workspace: self, pixelScale: captureScale,
                                                              complete: { [weak self] in self?.onComplete?(.saveAndCopy) },
                                                              cancel: { [weak self] in self?.onCancel?() }))
        toolbar = host; toolbar.isHidden = true; addSubview(toolbar)
        subscription = document.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshSelection() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInActiveApp, .inVisibleRect], owner: self)
        tracking = area; addTrackingArea(area)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        if !toolbar.isHidden, toolbar.frame.contains(p) { return super.hitTest(point) }
        if isActive, let rect = selection, handle(at: p, in: rect) != nil { return self }
        return super.hitTest(point)
    }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        if !toolbar.isHidden { addCursorRect(toolbar.frame, cursor: .arrow) }
        if isActive, let rect = selection {
            for (index, point) in handles(rect).enumerated() {
                addCursorRect(CGRect(x: point.x-6, y: point.y-6, width: 12, height: 12),
                              cursor: index == 1 || index == 5 ? .resizeUpDown : index == 3 || index == 7 ? .resizeLeftRight : .crosshair)
            }
        }
    }
    private func clearHover() {
        lookup?.cancel(); lookup = nil; hoverSequence += 1
        hoveredControl = nil; windowIndex = nil; needsDisplay = true
    }
    // A background control can extend behind the front window during the AX lookup delay.
    func controlCandidate(_ rect: CGRect?, at point: CGPoint) -> CGRect? {
        guard let rect, rect.contains(point), windowRect(at: point)?.contains(rect) == true else { return nil }
        return rect
    }
    private func findControl(at point: CGPoint) {
        guard let picker = controlPicker, isActive, dragStart == nil else { return }
        lookup?.cancel(); hoverSequence += 1
        if hoveredControl != nil, controlCandidate(hoveredControl, at: point) == nil {
            hoveredControl = nil; needsDisplay = true
        }
        let sequence = hoverSequence, display = self.display
        let work = DispatchWorkItem { [weak self] in
            let rect = picker.control(at: point, display: display)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.hoverSequence == sequence, self.selection == nil,
                      self.isActive, self.window != nil else { return }
                self.hoveredControl = rect
                self.needsDisplay = true
            }
        }
        lookup = work
        Self.lookupQueue.asyncAfter(deadline: .now() + 0.055, execute: work)
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { clearHover() }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !toolbar.isHidden, toolbar.frame.contains(p) { NSCursor.arrow.set(); return }
        if windowPickMode, selection == nil {
            if event.type == .mouseMoved || windowIndex == nil {
                windowIndex = pickableWindows.firstIndex { $0.contains(p) }
                updateSelectionAccessibility()
                needsDisplay = true
            }
            NSCursor.crosshair.set(); return
        }
        if selection == nil { findControl(at: p) }
        if let rect = selection, let index = handle(at: p, in: rect) {
            (index == 1 || index == 5 ? NSCursor.resizeUpDown : index == 3 || index == 7 ? .resizeLeftRight : .crosshair).set()
        } else if !canvas.isHidden && canvas.frame.contains(p) {
            canvas.mouseMoved(with: event)
        } else { NSCursor.crosshair.set() }
    }
    override func cursorUpdate(with event: NSEvent) { mouseMoved(with: event) }

    func refreshSelection() {
        let rect = isActive ? selection : nil
        canvas.isHidden = rect == nil || rect!.width < 4 || rect!.height < 4
        toolbar.isHidden = canvas.isHidden || drawingSelection
        if let rect = rect, !canvas.isHidden {
            canvas.imageRectOverride = CGRect(x: -rect.minX, y: -rect.minY, width: bounds.width, height: bounds.height)
            canvas.frame = rect; canvas.update(document: document)
            toolbar.frame = Self.toolbarFrame(selection: rect, bounds: bounds)
        }
        updateScrollPrompt()
        if dragStart == nil { updateSelectionAccessibility() }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true; chrome.needsDisplay = true
    }

    fileprivate var canStartScrolling: Bool {
        guard let selection else { return false }
        return selection.width >= 80 && selection.height >= 100
    }

    fileprivate func hideScrollPrompt() {
        scrollPrompt?.removeFromSuperview()
        scrollPrompt = nil
    }

    private func updateScrollPrompt() {
        let region = isActive && allowScrolling && dragStart == nil && canStartScrolling ? selection : nil
        defer { lastPromptSelection = region }
        guard let region, document.tool == .select, document.marks.isEmpty,
              document.editingTextID == nil, !canvas.imageText.isInteracting else {
            hideScrollPrompt()
            return
        }
        guard region != lastPromptSelection else { return }
        hideScrollPrompt()
        let compact = region.width < 176
        let prompt = NSHostingView(rootView: ScrollStartPrompt(compact: compact))
        let size = CGSize(width: compact ? 72 : 168, height: compact ? 64 : 52)
        prompt.frame = CGRect(x: region.midX - size.width / 2, y: region.midY - size.height / 2,
                              width: size.width, height: size.height)
        chrome.addSubview(prompt)
        scrollPrompt = prompt
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak prompt] in
            guard let prompt, self?.scrollPrompt === prompt else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
                prompt.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                if self?.scrollPrompt === prompt { self?.hideScrollPrompt() }
            }
        }
    }

    static func toolbarFrame(selection rect: CGRect, bounds: CGRect) -> CGRect {
        let width = min(CaptureStyle.toolbarSize.width, bounds.width - 24), height = CaptureStyle.toolbarSize.height
        let x = min(bounds.maxX-width-12, max(bounds.minX+12, rect.maxX-width))
        let y: CGFloat
        if rect.minY-bounds.minY >= height+20 { y = rect.minY-height-12 }
        else if bounds.maxY-rect.maxY >= height+20 { y = rect.maxY+12 }
        else { y = min(bounds.maxY-height-12, max(bounds.minY+12, rect.minY+12)) }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image = document.image else { return }
        image.draw(in: bounds)
        let rect = isActive ? (selection ?? (windowPickMode ? hoveredWindow : hoveredControl)) : nil
        let mask = NSBezierPath(rect: bounds); mask.windingRule = .evenOdd
        if let rect = rect { mask.appendRect(rect) }
        NSColor(calibratedWhite: 0.08, alpha: 0.36).setFill(); mask.fill()
        if selection == nil, let rect = rect {
            CaptureStyle.selection.setStroke()
            let outline = NSBezierPath(rect: rect); outline.lineWidth = 2; outline.stroke()
        }
        if selection == nil {
            let number = windowIndex.map { "窗口 \($0 + 1)/\(pickableWindows.count)" } ?? (pickableWindows.isEmpty ? "本屏无可选窗口" : "选择窗口")
            let text = windowPickMode ? "\(number) · 方向键切换 · 回车或单击选取 · 空格返回 · Esc 取消" :
                (controlPicker == nil ? "拖动框选截图区域" : "单击选择高亮控件 · 拖动自由框选") + " · 空格选窗口 · Esc 取消"
            let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor(CaptureStyle.ink), .font: NSFont.systemFont(ofSize: 14, weight: .medium)]
            let size = (text as NSString).size(withAttributes: attrs)
            var pill = CGRect(x: max(12, (bounds.width-size.width-32)/2), y: bounds.height-68, width: size.width+32, height: 38)
            if let rect = rect, rect.intersects(pill), rect.minY > 68 { pill.origin.y = 30 }
            NSColor.white.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 10, yRadius: 10).fill()
            (text as NSString).draw(at: CGPoint(x: pill.minX+16, y: pill.minY+11), withAttributes: attrs)
        }
    }
    fileprivate func drawChrome() {
        if isActive, let rect = selection {
            CaptureStyle.selection.setStroke()
            let border = NSBezierPath(rect: rect); border.lineWidth = 1.5; border.stroke()
            for point in handles(rect) {
                let handle = NSBezierPath(roundedRect: CGRect(x: point.x-3, y: point.y-3, width: 6, height: 6), xRadius: 1, yRadius: 1)
                NSColor.white.setFill(); handle.fill(); CaptureStyle.selection.setStroke(); handle.stroke()
            }
            let text = "\(Int((document.captureRegion?.width ?? 0).rounded())) × \(Int((document.captureRegion?.height ?? 0).rounded())) px"
            let attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor(CaptureStyle.ink), .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]
            let size = (text as NSString).size(withAttributes: attrs)
            let roomAbove = rect.maxY + 29 <= bounds.height && (toolbar.isHidden || toolbar.frame.minY < rect.maxY)
            let y = roomAbove ? rect.maxY + 8 : max(8, rect.minY - 29)
            let pill = CGRect(x: max(8, min(bounds.width-size.width-24, rect.minX)), y: y, width: size.width+16, height: 21)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
            (text as NSString).draw(at: CGPoint(x: pill.minX+8, y: pill.minY+4), withAttributes: attrs)
        }
    }
    private func handles(_ rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY),
         CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)]
    }
    private func handle(at p: CGPoint, in rect: CGRect) -> Int? {
        if let index = handles(rect).firstIndex(where: { hypot($0.x-p.x, $0.y-p.y) <= 7 }) { return index }
        guard rect.insetBy(dx: -5, dy: -5).contains(p) else { return nil }
        if abs(p.x-rect.minX) <= 5 { return 7 }; if abs(p.x-rect.maxX) <= 5 { return 3 }
        if abs(p.y-rect.minY) <= 5 { return 1 }; if abs(p.y-rect.maxY) <= 5 { return 5 }
        return nil
    }
    override func mouseDown(with event: NSEvent) {
        clearScrollIntent()
        if spaceToMove { spaceAction = .move }
        onActivate?(); isActive = true; window?.makeKey(); window?.makeFirstResponder(self)
        document.commitTextEditing()
        let p = convert(event.locationInWindow, from: nil)
        if windowPickMode, selection == nil, let rect = windowRect(at: p) {
            selectWindow(rect); return
        }
        clickCandidate = selection == nil ? controlCandidate(hoveredControl, at: p) : nil
        clearHover()
        document.beginEditing(); dragStart = p; initialSelection = selection; selectionChanged = false
        if let rect = selection, let index = handle(at: p, in: rect) {
            resizeHandle = index; drawingSelection = false
        } else if let rect = selection, rect.contains(p) {
            resizeHandle = nil; drawingSelection = false; NSCursor.closedHand.set()
        } else {
            resizeHandle = nil; drawingSelection = true; document.select(nil); document.tool = .select
            document.captureRegion = nil
        }
        refreshSelection()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let raw = convert(event.locationInWindow, from: nil)
        let p = CGPoint(x: min(bounds.maxX, max(0, raw.x)), y: min(bounds.maxY, max(0, raw.y)))
        var rect: CGRect
        if drawingSelection {
            rect = CGRect(x: min(start.x,p.x), y: min(start.y,p.y), width: abs(start.x-p.x), height: abs(start.y-p.y)).intersection(bounds)
        } else if let initial = initialSelection, let index = resizeHandle {
            var left = initial.minX, right = initial.maxX, bottom = initial.minY, top = initial.maxY
            if [0,6,7].contains(index) { left = min(p.x,right-8) }
            if [2,3,4].contains(index) { right = max(p.x,left+8) }
            if [0,1,2].contains(index) { bottom = min(p.y,top-8) }
            if [4,5,6].contains(index) { top = max(p.y,bottom+8) }
            rect = CGRect(x: left, y: bottom, width: right-left, height: top-bottom)
        } else if let initial = initialSelection {
            rect = CGRect(x: min(bounds.width-initial.width, max(0, initial.minX+raw.x-start.x)),
                          y: min(bounds.height-initial.height, max(0, initial.minY+raw.y-start.y)), width: initial.width, height: initial.height)
        } else { return }
        guard !rect.isNull else { return }
        document.captureRegion = pixels(rect); selectionChanged = document.captureRegion != initialSelection.map(pixels)
        refreshSelection()
    }
    override func mouseUp(with event: NSEvent) {
        guard let start = dragStart else { return }
        let end = convert(event.locationInWindow, from: nil)
        if let candidate = clickCandidate, hypot(start.x-end.x, start.y-end.y) < 3 {
            document.captureRegion = pixels(candidate)
            selectionChanged = true
        } else { mouseDragged(with: event) }
        clickCandidate = nil
        if let rect = document.captureRegion, rect.width >= 8, rect.height >= 8 {
            document.captureRegion = rect.integral.intersection(CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height))
            document.endEditing(changed: selectionChanged)
        } else { document.cancelEditing() }
        dragStart = nil; resizeHandle = nil; drawingSelection = false
        refreshSelection()
        if selection != nil { window?.makeFirstResponder(canvas) }
    }
    fileprivate func clearScrollIntent() {
        wheelDistance = 0
        if !scrollHint.message.isEmpty { scrollHint.message = "" }
    }

    override func scrollWheel(with event: NSEvent) {
        guard allowScrolling, isActive, dragStart == nil, !spaceToMove, document.editingTextID == nil,
              !canvas.imageText.isInteracting, NSEvent.pressedMouseButtons == 0,
              event.momentumPhase.isEmpty, event.phase.intersection([.ended, .cancelled]).isEmpty,
              event.modifierFlags.intersection([.control, .command, .option, .shift]).isEmpty,
              event.scrollingDeltaY < -abs(event.scrollingDeltaX),
              let selection, let window else { wheelDistance = 0; return }
        let location = event.window == nil ? window.convertPoint(fromScreen: event.locationInWindow) : event.locationInWindow
        let point = convert(location, from: nil)
        guard selection.contains(point), !toolbar.frame.contains(point) else { wheelDistance = 0; return }

        // A mouse notch is deliberate. Accumulate only adjacent samples of the same trackpad gesture.
        var wheel = event.cgEvent?.copy()
        if event.hasPreciseScrollingDeltas {
            if event.phase.contains(.began) || event.timestamp - lastWheelTime > 0.25 { wheelDistance = 0 }
            lastWheelTime = event.timestamp
            wheelDistance -= event.scrollingDeltaY
            guard wheelDistance >= 12 else { return }
            if wheelDistance > -event.scrollingDeltaY {
                wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: -Int32(clamping: Int(wheelDistance.rounded())), wheel2: 0, wheel3: 0)
                wheel?.location = event.cgEvent?.location ?? .zero
                wheel?.flags = []
            }
        }
        startScrolling(wheel: wheel)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?(); return }
        if handleCaptureShortcut(event) { return }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "z" {
            if event.modifierFlags.contains(.shift) { document.redo() } else { document.undo() }
            refreshSelection(); return
        }
        super.keyDown(with: event)
    }
    func reselect() {
        document.commitTextEditing(); document.beginEditing(); document.captureRegion = nil; document.select(nil)
        document.tool = .select; document.endEditing(changed: true); refreshSelection()
        window?.makeFirstResponder(self)
    }
    private func windowRect(at point: CGPoint) -> CGRect? {
        windowCandidates.first { $0.contains(point) }
    }
    private func selectWindow(_ rect: CGRect) {
        document.beginEditing(); document.captureRegion = pixels(rect).integral
        document.endEditing(changed: true); windowPickMode = false
        refreshSelection(); window?.makeFirstResponder(canvas)
    }
    private func updateSelectionAccessibility(announce: Bool = false) {
        var text = "屏幕 \(screenNumber)"
        if let region = document.captureRegion {
            text += "，选区宽 \(Int(region.width.rounded())) 像素，高 \(Int(region.height.rounded())) 像素"
        } else if windowPickMode, let windowIndex, let window = hoveredWindow {
            let rect = pixels(window).integral
            text += "，第 \(windowIndex + 1) 个窗口，共 \(pickableWindows.count) 个，宽 \(Int(rect.width)) 像素，高 \(Int(rect.height)) 像素"
        } else if windowPickMode && pickableWindows.isEmpty {
            text += "，没有可选窗口，按空格返回框选"
        } else { text += "，未建立选区" }
        setAccessibilityValue(text)
        if announce, window?.isKeyWindow == true {
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
    func pinSelection(as disposition: CaptureDisposition) {
        guard allowScrolling, selection != nil, document.editingTextID == nil, dragStart == nil else { return }
        onComplete?(disposition)
    }
    @discardableResult func handleCaptureShortcut(_ event: NSEvent) -> Bool {
        let canvasFocused = window?.firstResponder === canvas || window?.firstResponder === canvas.imageText || window?.firstResponder === self
        if event.type == .keyUp, event.keyCode == 49 {
            let action = spaceAction
            spaceAction = nil
            guard action != nil, canvasFocused, document.editingTextID == nil else { return false }
            if action == .pin, event.isPlainSpace, isActive, selection != nil, dragStart == nil, NSEvent.pressedMouseButtons == 0 {
                onComplete?(.pin)
            }
            return true
        }
        if spaceToMove { spaceAction = .move }
        guard event.type == .keyDown, document.editingTextID == nil else { return false }
        if event.isPlainSpace, canvasFocused {
            guard !event.isARepeat, dragStart == nil else { return true }
            if selection == nil {
                windowPickMode.toggle(); needsDisplay = true
                updateSelectionAccessibility(announce: true)
            } else if isActive {
                spaceAction = allowScrolling && NSEvent.pressedMouseButtons == 0 ? .pin : .move
            }
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            guard !event.isARepeat else { return true }
            if selection != nil { onComplete?(.saveAndCopy) }
            else if windowPickMode, canvasFocused, dragStart == nil, let rect = hoveredWindow {
                onActivate?(); isActive = true
                selectWindow(rect)
                updateSelectionAccessibility(announce: true)
            }
            return true
        }
        if windowPickMode, selection == nil, dragStart == nil, canvasFocused, (123...126).contains(event.keyCode),
           event.modifierFlags.intersection([.shift, .command, .control, .option]).isEmpty {
            let count = pickableWindows.count
            guard count > 0 else { return true }
            let delta = event.keyCode == 123 || event.keyCode == 126 ? -1 : 1
            windowIndex = ((windowIndex ?? (delta < 0 ? 0 : -1)) + delta + count) % count
            needsDisplay = true
            updateSelectionAccessibility(announce: true)
            return true
        }
        guard selection != nil else { return false }
        if (123...126).contains(event.keyCode), document.selectedID == nil, dragStart == nil, canvasFocused {
            return nudgeSelection(event)
        }
        if allowScrolling, event.isCapturePinShortcut {
            if !event.isARepeat { onComplete?(.pin) }
            return true
        }
        return false
    }
    private func nudgeSelection(_ event: NSEvent) -> Bool {
        guard var rect = document.captureRegion else { return false }
        let modifiers = event.modifierFlags.intersection([.shift, .command, .control, .option])
        let dx: CGFloat = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
        let dy: CGFloat = event.keyCode == 125 ? -1 : event.keyCode == 126 ? 1 : 0
        if modifiers.isEmpty {
            rect = rect.offsetBy(dx: dx, dy: dy)
        } else if modifiers == .command || modifiers == .shift {
            let delta: CGFloat = modifiers == .command ? 1 : -1
            if dx < 0 { rect.origin.x -= delta }
            if dy < 0 { rect.origin.y -= delta }
            rect.size.width += abs(dx) * delta
            rect.size.height += abs(dy) * delta
        } else { return false }
        let bounds = CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height)
        guard bounds.contains(rect), rect.width >= 8, rect.height >= 8 else { return true }
        document.beginEditing(); document.captureRegion = rect; document.endEditing(changed: true)
        clearScrollIntent(); refreshSelection()
        updateSelectionAccessibility(announce: true)
        return true
    }
    func startScrolling(disposition: CaptureDisposition = .saveAndCopy, wheel: CGEvent? = nil) {
        hideScrollPrompt()
        clearScrollIntent()
        guard allowScrolling, isActive, dragStart == nil, !spaceToMove, document.editingTextID == nil,
              let pixels = document.captureRegion?.integral else { return }
        guard !canvas.imageText.isInteracting else {
            scrollHint.message = "请先结束文字操作"; return
        }
        guard canStartScrolling else { scrollHint.message = "长截图至少需要 80 × 100 点"; return }
        guard let initial = selectedDocument(forScrolling: true) else {
            scrollHint.message = "无法读取选区，请重新框选"; return
        }
        onScroll?(display.id, pixels, initial, disposition, wheel)
    }
    func selectedDocument(forScrolling: Bool = false) -> AnnotationDocument? {
        canvas.commitInlineTextEditing()
        document.commitTextEditing()
        guard let region = document.captureRegion?.integral, region.width >= 8, region.height >= 8,
              let cropped = snapshot.cropping(to: CGRect(x: region.minX, y: CGFloat(snapshot.height)-region.maxY,
                                                        width: region.width, height: region.height)) else { return nil }
        return document.selectedDocument(cropped: cropped, region: region, forScrolling: forScrolling)
    }
}

private struct ScrollStartPrompt: View {
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        Group {
            if compact {
                VStack(spacing: 4) {
                    icon
                    Text("滚动截长图").font(.system(size: 11, weight: .medium))
                }.frame(width: 66, height: 54).capturePanel(radius: 12)
            } else {
                HStack(spacing: 8) {
                    icon
                    Text("向下滚动截长图").font(.system(size: 13, weight: .medium))
                }.padding(.horizontal, 14).frame(height: 38).capturePanel(radius: 19)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("在选区内向下滚动截长图")
    }

    private var icon: some View {
        HStack(spacing: 2) {
            Image(systemName: "computermouse").font(.system(size: 19, weight: .medium))
            Image(systemName: "chevron.down.2").font(.system(size: 12, weight: .bold))
        }
        .foregroundColor(Color(CaptureStyle.selection))
        .opacity(dimmed ? 0.35 : 1)
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.5).repeatCount(4, autoreverses: true)) { dimmed = true }
            }
        }
    }
}

private final class RegionCaptureChrome: NSView {
    weak var workspace: RegionCaptureWorkspace?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { workspace?.drawChrome() }
}

final class RegionAnnotationCanvas: CanvasView {
    weak var workspace: RegionCaptureWorkspace?
    private var movingBoundary = false
    override func mouseDown(with event: NSEvent) {
        workspace?.hideScrollPrompt()
        workspace?.clearScrollIntent()
        if workspace?.spaceToMove == true || (document.tool == .select && !hitsAnnotation(with: event)) {
            if event.clickCount == 2 { workspace?.onComplete?(.saveAndCopy); return }
            if workspace?.spaceToMove != true && imageText.begin(event) {
                document.select(nil)
                return
            }
            imageText.dismiss()
            movingBoundary = true; workspace?.mouseDown(with: event); return
        }
        super.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        if movingBoundary { workspace?.mouseDragged(with: event) } else { super.mouseDragged(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        if movingBoundary { movingBoundary = false; workspace?.mouseUp(with: event) } else { super.mouseUp(with: event) }
    }
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if workspace?.spaceToMove == true || (document.tool == .select && !hitsAnnotation(with: event) && !imageText.hitsText(event)) { NSCursor.openHand.set() }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { workspace?.onCancel?(); return }
        if event.keyCode == 36 || event.keyCode == 76 { workspace?.onComplete?(.saveAndCopy); return }
        super.keyDown(with: event)
    }
}

extension NSEvent {
    var isPlainSpace: Bool {
        keyCode == 49 && modifierFlags.intersection([.command, .option, .control, .shift, .function]).isEmpty
    }

    var isCapturePinShortcut: Bool {
        type == .keyDown && charactersIgnoringModifiers?.lowercased() == "t" &&
            modifierFlags.intersection([.command, .option, .control, .shift]) == .command
    }
}

private struct RegionCaptureToolbar: View {
    @ObservedObject var document: AnnotationDocument
    @ObservedObject var scrollHint: ScrollHint
    unowned let workspace: RegionCaptureWorkspace
    let pixelScale: CGFloat
    let complete: () -> Void
    let cancel: () -> Void

    var body: some View {
        CaptureAnnotationTools(document: document, pixelScale: pixelScale,
                               overlay: workspace.allowScrolling ? workspace.canvas.imageText : nil,
                               hint: hint,
                               warning: scrollHint.message,
                               completeTitle: workspace.allowScrolling ? nil : "保存并复制后识别",
                               complete: complete, cancel: cancel) {
            if workspace.allowScrolling {
                Button { [weak workspace] in workspace?.startScrolling() } label: {
                    Label("长截图", systemImage: "computermouse")
                }
                .buttonStyle(CaptureButtonStyle(selected: true))
                .disabled(document.editingTextID != nil)
                .help("在选区内向下滚动即可拼接，也可以点此开始。选区至少需要 80 × 100 点。")
            } else {
                Label("屏幕文字识别", systemImage: "text.viewfinder").font(.headline)
            }
        } action: {
            if workspace.allowScrolling {
                TemporaryPinButton { [weak workspace] in workspace?.onComplete?(.temporaryPin) }
                Button { [weak workspace] in workspace?.onComplete?(.pin) } label: {
                    CapturePinLabel()
                }.help("保存、复制并贴到屏幕（空格或 ⌘T）")
            } else {
                Button("仅识别") { [weak workspace] in workspace?.onComplete?(.recognitionOnly) }
                    .help("不保存截图，保留剪贴板内容")
            }
        }
    }

    private var hint: String {
        if !workspace.allowScrolling { return "仅识别不存图、不改剪贴板 · 回车保存并复制后识别" }
        return "方向键微调 · 按住空格拖动 · 回车完成 · Esc 取消"
    }
}
