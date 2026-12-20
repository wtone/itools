import AppKit
import SwiftUI
import IToolsCore

/// A single selection stays locked while the target application continues receiving scrolling.
final class ScrollingCaptureController: ObservableObject {
    struct Output { let document: AnnotationDocument; let frames: Int; let disposition: CaptureDisposition }
    var onReturnToSelection: (() -> Void)?
    private static let escapeShortcutID: UInt32 = 0x455343
    private var registeredEscape = false
    private static let pinShortcutID: UInt32 = 0x50494E
    private static let spaceShortcutID: UInt32 = 0x535043
    @Published private(set) var registeredPinShortcut = false
    @Published private(set) var registeredSpaceShortcut = false
    private var activationObservers: [NSObjectProtocol] = []
    private var syntheticShortcuts: (keys: HotKeyRegistering, targetActive: () -> Bool)?
    private var hotKeys: HotKeyRegistering { syntheticShortcuts?.keys ?? HotKeyCenter.shared }
    private(set) var disposition: CaptureDisposition
    @Published private(set) var started = false
    @Published private(set) var paused = false
    @Published private(set) var limitReached = false
    @Published private(set) var processing = false
    @Published private(set) var finishing = false
    @Published private(set) var preparingEditor = false
    @Published private(set) var count = 0
    @Published private(set) var height = 0
    @Published private(set) var lastGrowth = 0
    private var unchangedSamples = 0
    @Published private(set) var message = "框选一次，连续捕获整个滚动区域"
    @Published private(set) var preview: NSImage?
    @Published private(set) var needsRealignment = false
    @Published private(set) var reviewingPartial = false
    private var originalDisposition: CaptureDisposition?
    private var toolbar: NSPanel?
    private let document: AnnotationDocument
    private(set) var editorWindow: SelectionWindow?
    private var overlay: CaptureRegionOverlay?
    var hasVisibleCaptureMask: Bool { overlay?.captureAnchor?.isVisible == true }
    private var timer: Timer?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var target: NSRunningApplication?
    private var targetWindow: CaptureWindowTarget?
    private var targetWindows: [CaptureWindowTarget] = []
    private var displaySnapshot: [CaptureDisplayGeometry] = []
    private var screenObserver: NSObjectProtocol?
    private var selectionSession: UUID?
    private var captureRect = CGRect.zero
    private var stitcher = ScrollingStitcher()
    private var pendingInsertions: [(pixels: Int, footerHeight: Int)] = []
    private var generation = 0
    private var finalSample = false
    private var startAfterFirstSample = false
    private var pausedForOcclusion = false
    private var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var startedAt: TimeInterval = 0
    private var pausedAt: TimeInterval?
    private let queue = DispatchQueue(label: "app.itools.scrolling-capture", qos: .userInitiated)
    private let frameProvider: (CGRect, CGWindowID) -> CGImage?
    private let synthetic: Bool
    private var completion: ((Output?) -> Void)?

    init(document: AnnotationDocument = AnnotationDocument(), disposition: CaptureDisposition = .saveAndCopy, frameProvider: ((CGRect, CGWindowID) -> CGImage?)? = nil) {
        self.document = document; self.disposition = disposition
        self.synthetic = frameProvider != nil
        self.frameProvider = frameProvider ?? { rect, sourceID in
            // WindowServer truncates fractional point sizes. Read whole points, then restore
            // the exact pixel bounds of the frozen selection, including half-point origins.
            let bounds = rect.integral
            // Sample the selected window alone, even if a different window appears during the read.
            guard let image = CGWindowListCreateImage(bounds, .optionIncludingWindow, sourceID,
                                                      [.bestResolution, .boundsIgnoreFraming]) else { return nil }
            if bounds == rect { return image }
            let crop = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                .applying(CGAffineTransform(scaleX: CGFloat(image.width) / bounds.width,
                                            y: CGFloat(image.height) / bounds.height))
            return image.cropping(to: crop)
        }
    }

    /// Drive the real asynchronous sampling/timer/finalization path without showing windows or reading the desktop.
    func prepareSyntheticCheck(autoStart: Bool = false, now: (() -> TimeInterval)? = nil, pixelLimit: Int? = nil,
                               shortcuts: (keys: HotKeyRegistering, targetActive: () -> Bool)? = nil,
                               completion: @escaping (Output?) -> Void) {
        precondition(synthetic && ProcessInfo.processInfo.arguments.contains("--smoke-test"))
        syntheticShortcuts = shortcuts
        if let now { self.now = now }
        if let pixelLimit { stitcher = ScrollingStitcher(pixelLimit: pixelLimit) }
        self.completion = completion; startAfterFirstSample = autoStart
        displaySnapshot = NSScreen.screens.compactMap(\.captureGeometry)
        guard let display = displaySnapshot.first else { cancel(); return }
        let selection = CGRect(x: display.frame.minX + 16, y: display.frame.minY + 16, width: 160, height: 120)
        captureRect = CaptureDisplayGeometry.quartzRect(fromGlobal: selection, primaryTop: displaySnapshot[0].frame.maxY)
        overlay = CaptureRegionOverlay(displays: displaySnapshot, selectedDisplayID: display.id, selection: selection)
        sample()
    }

    func select(completion: @escaping (Output?) -> Void) {
        self.completion = completion
        NSApp.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self, self.completion != nil else { return }
            self.targetWindows = Self.visibleTargetWindows()
            self.selectionSession = RegionSelector.shared.select(prompt: "在任意屏幕框选滚动内容 · Esc 取消", restoreWindows: false,
                                         cancelled: { [weak self] in self?.cancel() }) { [weak self] id, pixels in
                self?.selectionSession = nil
                self?.prepare(displayID: id, pixels: pixels)
            }
        }
    }
    func selectExisting(displayID: CGDirectDisplayID, pixels: CGRect,
                        preferredTarget: CaptureWindowTarget?, initialWheel: CGEvent? = nil,
                        releaseSelection: (() -> Void)?, completion: @escaping (Output?) -> Void) {
        self.completion = completion
        startAfterFirstSample = true
        targetWindow = preferredTarget
        prepare(displayID: displayID, pixels: pixels, releaseSelection: releaseSelection)
        // Let WindowServer retire the frozen selection before routing the user's first tick.
        guard let initialWheel, let preferredTarget, CGPreflightPostEventAccess() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.completion != nil, !self.finishing, !self.paused, !self.preparingEditor,
                  let anchor = self.overlay?.captureAnchor, self.target?.isActive == true,
                  let pointer = CGEvent(source: nil)?.location, self.captureRect.contains(pointer),
                  self.captureRect.contains(initialWheel.location),
                  Self.unobstructed(preferredTarget, in: self.captureRect, windows: Self.visibleTargetWindows(
                      below: CGWindowID(anchor.windowNumber), display: CGDisplayBounds(displayID))) else { return }
            initialWheel.post(tap: .cghidEventTap)
        }
    }
    private func prepare(displayID: CGDirectDisplayID, pixels: CGRect, releaseSelection: (() -> Void)? = nil) {
        var releaseSelection = releaseSelection
        defer { releaseSelection?() }
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) == displayID }) else { cancel(); return }
        guard let geometry = screen.captureGeometry, let selected = geometry.globalPoints(from: pixels) else { cancel(); return }
        guard selected.width >= 80, selected.height >= 100 else {
            NoticeCenter.shared.report(UserFacingError("请框选至少 80 × 100 点的滚动内容区域。")); cancel(); return
        }
        displaySnapshot = NSScreen.screens.compactMap(\.captureGeometry)
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        captureRect = CaptureDisplayGeometry.quartzRect(fromGlobal: selected, primaryTop: primaryTop)
        let center = CGPoint(x: captureRect.midX, y: captureRect.midY)
        targetWindow = targetWindow ?? targetWindows.first { $0.bounds.contains(center) }
        target = targetWindow.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
        targetWindows.removeAll()
        let overlay = CaptureRegionOverlay(displays: displaySnapshot, selectedDisplayID: displayID, selection: selected)
        self.overlay = overlay; overlay.show()
        let panelFrame = RegionCaptureWorkspace.toolbarFrame(selection: selected, bounds: screen.frame)
        let panel = NSPanel(contentRect: panelFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: CaptureRegionOverlay.level.rawValue + 1)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; panel.sharingType = .none
        let host = NSHostingView(rootView: ScrollingCaptureHUD(controller: self))
        host.frame = CGRect(origin: .zero, size: panelFrame.size)
        panel.contentView = host
        toolbar = panel
        target?.activate(options: [.activateIgnoringOtherApps])
        panel.orderFrontRegardless()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            guard let self = self, !self.paused, self.displaySnapshot != NSScreen.screens.compactMap(\.captureGeometry) else { return }
            self.message = "显示器布局已变化，保留当前结果"; self.finish(captureFinalFrame: false)
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, !event.isARepeat, self?.registeredEscape == false,
                  self?.target?.isActive == true else { return }
            self?.returnToSelection()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.document.editingTextID == nil else { return event }
            if event.keyCode == 53 {
                if event.isARepeat { return nil }
                if let editor = self.editorWindow {
                    guard event.window === editor else { return event }
                    if (editor.contentView as? ScrollingAnnotationWorkspace)?.canvas.imageText.dismiss() == true { return nil }
                    self.resumeCapture()
                } else {
                    self.returnToSelection()
                }
                return nil
            }
            if event.isCapturePinShortcut, self.started, let editor = self.editorWindow, event.window === editor {
                if !event.isARepeat { self.finish(as: .pin) }
                return nil
            }
            if let editor = self.editorWindow, event.window === editor, event.keyCode == 36 || event.keyCode == 76 {
                self.finish(); return nil
            }
            return event
        }
        releaseSelection?(); releaseSelection = nil
        sample()
    }
    func begin() {
        guard !started, !processing, stitcher.last != nil else { return }
        started = true; startedAt = now(); message = "首屏已保留，请在选区内继续向下滚动"
        target?.activate(options: [.activateIgnoringOtherApps])
        if !synthetic {
            activationObservers = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification].map { name in
                NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.updateCaptureShortcuts()
                }
            }
        }
        updateCaptureShortcuts()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private var captureActive: Bool {
        started && editorWindow == nil && !finishing && completion != nil &&
            (syntheticShortcuts?.targetActive() ?? (target?.isActive == true))
    }
    private var pinEnabled: Bool {
        captureActive && !pausedForOcclusion && !preparingEditor && !reviewingPartial && document.editingTextID == nil
    }
    func updateCaptureShortcuts() {
        let active = captureActive
        // Consume Esc while the source owns focus so it cannot also dismiss the captured page.
        if active && !registeredEscape {
            registeredEscape = hotKeys.register(Self.escapeShortcutID, key: 53, modifiers: 0) { [weak self] in
                guard let self, self.captureActive else { return }
                self.returnToSelection()
            } == noErr
        } else if !active && registeredEscape {
            hotKeys.unregister(Self.escapeShortcutID)
            registeredEscape = false
        }
        let enabled = pinEnabled
        let pin = { [weak self] in
            guard let self, self.pinEnabled else { return }
            self.finish(as: .pin)
        }
        if enabled && !registeredPinShortcut {
            let chord = KeyChord(17, 1)
            registeredPinShortcut = hotKeys.register(Self.pinShortcutID, key: chord.key, modifiers: chord.carbonModifiers, action: pin) == noErr
        } else if !enabled && registeredPinShortcut {
            hotKeys.unregister(Self.pinShortcutID)
            registeredPinShortcut = false
        }
        if enabled && !registeredSpaceShortcut {
            registeredSpaceShortcut = hotKeys.register(Self.spaceShortcutID, key: 49, modifiers: 0, action: pin) == noErr
        } else if !enabled && registeredSpaceShortcut {
            hotKeys.unregister(Self.spaceShortcutID)
            registeredSpaceShortcut = false
        }
    }
    private func tick() {
        guard started, !processing, !finishing, !preparingEditor, !reviewingPartial, editorWindow == nil else { return }
        guard !paused || pausedForOcclusion else { return }
        guard now() - startedAt < 180 else { stopAtLimit("已达时长上限"); return }
        guard displaySnapshot == NSScreen.screens.compactMap(\.captureGeometry) else { finish(captureFinalFrame: false); return }
        sample()
    }
    func retryFirstSample() {
        guard !started, !processing, count == 0 else { return }
        paused = false; sample()
    }
    private func sample() {
        guard !processing, let anchor = overlay?.captureAnchor else { return }
        processing = true
        let rect = captureRect, windowID = CGWindowID(anchor.windowNumber), token = generation, stitcher = self.stitcher, provider = frameProvider
        let source = targetWindow, synthetic = self.synthetic
        let display = anchor.screen?.captureGeometry.map { CGDisplayBounds($0.id) }
        // Use the unmarked frozen crop before the first wheel tick can move the source.
        let initial = startAfterFirstSample ? document.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) : nil
        queue.async { [weak self] in
            // Validate the entire sampled area on both sides of the WindowServer read.
            // A floating window may cover only the rows being appended, leaving the centre intact.
            func visible() -> Bool {
                if initial != nil || synthetic { return true }
                guard let source, source.id != kCGNullWindowID else { return false }
                return Self.unobstructed(source, in: rect, windows: Self.visibleTargetWindows(below: windowID, display: display))
            }
            let wasVisible = visible()
            let cg = wasVisible ? initial ?? provider(rect, source?.id ?? windowID) : nil
            let covered = !wasVisible || !visible()
            let frame = covered ? nil : cg.flatMap(Self.frame)
            let result = frame.map { stitcher.append($0) }
            let previewFrame: ScrollFrame?
            if case .added? = result { previewFrame = stitcher.output } else { previewFrame = nil }
            let thumbnail: NSImage? = previewFrame.flatMap { frame in
                Self.image(frame).map { image in
                    let preview = NSImage(size: NSSize(width: 80, height: 100))
                    preview.lockFocus()
                    let size = image.size, factor = min(80 / size.width, 100 / size.height)
                    image.draw(in: CGRect(x: (80-size.width*factor)/2, y: (100-size.height*factor)/2, width: size.width*factor, height: size.height*factor))
                    preview.unlockFocus(); return preview
                }
            }
            DispatchQueue.main.async {
                guard let self = self, token == self.generation else { return }
                self.processing = false
                guard let result = result else {
                    if self.pausedAt != nil && !self.finishing && !self.preparingEditor { return }
                    self.paused = true; self.pausedForOcclusion = covered
                    self.needsRealignment = self.count > 0
                    self.message = covered ? "请移开遮挡窗口并恢复原选区，返回后自动继续" : "无法读取选区，请检查屏幕录制权限"
                    if self.count > 0 && (self.finishing || self.preparingEditor) {
                        self.reviewPartial(covered ? "选区被遮挡或窗口已变化" : "无法读取最后一帧")
                    } else if covered && !self.started {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                            guard let self, self.completion != nil, self.pausedForOcclusion else { return }
                            self.retryFirstSample()
                        }
                    }
                    self.updateCaptureShortcuts()
                    return
                }
                if self.pausedForOcclusion {
                    self.pausedForOcclusion = false; self.paused = false; self.unchangedSamples = 0
                    self.updateCaptureShortcuts()
                }
                if result != .unchanged { self.unchangedSamples = 0 }
                switch result {
                case .added(let pixels):
                    self.count = stitcher.count; self.height = stitcher.height
                    self.lastGrowth = stitcher.count > 1 ? pixels : 0
                    if stitcher.count > 1 {
                        // A changing footer moves the insertion point between editor visits.
                        if self.pendingInsertions.last?.footerHeight == stitcher.footerHeight {
                            self.pendingInsertions[self.pendingInsertions.count - 1].pixels += pixels
                        } else {
                            self.pendingInsertions.append((pixels, stitcher.footerHeight))
                        }
                    }
                    self.needsRealignment = false
                    self.preview = thumbnail
                    if !self.paused && !self.finishing {
                        self.message = self.started ? "请在选区内继续向下滚动" : "点击开始捕获后，在选区内向下滚动"
                    }
                case .unchanged:
                    if self.needsRealignment {
                        self.needsRealignment = false
                        self.message = "已回到拼接位置，请继续向下滚动"
                    }
                    guard self.started, !self.paused, !self.finishing else { break }
                    self.unchangedSamples += 1
                    if self.unchangedSamples == 6 {
                        self.message = self.count == 1 ? "未新增内容，可继续向下滚动或保存当前区域" : "未新增内容，滚动到底可点绿色对勾完成"
                    }
                case .unmatched, .reversed:
                    self.needsRealignment = true
                    if !self.paused && !self.finishing {
                        self.message = result == .reversed ? "向上滚动未拼接，请继续向下滚动" : "滚动过快或内容变化 · 请回滚少许后缓慢向下"
                    }
                case .limit:
                    self.stopAtLimit("已达大小上限")
                    return
                }
                if self.finishing {
                    if !self.finalSample { self.sampleFinalFrame() }
                    else if self.needsRealignment { self.reviewPartial("末段未拼接") }
                    else { self.completeOutput() }
                    return
                }
                if self.preparingEditor { self.showEditor(); return }
                if self.startAfterFirstSample && self.count > 0 {
                    self.startAfterFirstSample = false; self.begin()
                    return
                }
            }
        }
    }
    private func pauseCapture() {
        if pausedAt == nil { pausedAt = now() }
        paused = true; pausedForOcclusion = false
    }
    private func resumeSampling() {
        if let pausedAt { startedAt += now() - pausedAt; self.pausedAt = nil }
        paused = false; pausedForOcclusion = false; unchangedSamples = 0
        target?.activate(options: [.activateIgnoringOtherApps])
    }
    private func stopAtLimit(_ reason: String) {
        timer?.invalidate(); timer = nil
        pauseCapture()
        limitReached = true; finishing = false; finalSample = false
        message = reason + (needsRealignment ? "，末段未拼接" : "，仅保留已拼部分")
        updateCaptureShortcuts()
        if preparingEditor { showEditor() }
    }
    func togglePause() {
        guard started, !limitReached, !finishing, !preparingEditor, !reviewingPartial, editorWindow == nil else { return }
        if paused { resumeSampling(); message = "继续捕获 · 保持在同一个滚动区域" }
        else { pauseCapture(); message = "已暂停，可标注或继续捕获" }
        updateCaptureShortcuts()
    }
    func annotate() {
        guard started, count > 0, !finishing, !preparingEditor, !reviewingPartial, editorWindow == nil, completion != nil else { return }
        let wasPaused = paused
        pauseCapture(); preparingEditor = true
        updateCaptureShortcuts()
        if !limitReached { message = "正在准备长图…" }
        // Let an in-flight append finish before reading the stitcher's rows.
        if processing { return }
        if wasPaused { showEditor(); return }
        // Include a manual scroll between ticks.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, self.completion != nil, !self.finishing, self.preparingEditor else { return }
            self.sample()
        }
    }
    private func updateDocument() -> Bool {
        guard let frame = stitcher.output, let image = Self.image(frame) else { return false }
        document.updateScrollingImage(image, insertions: pendingInsertions)
        pendingInsertions.removeAll()
        return true
    }
    private func showEditor() {
        guard !needsRealignment || limitReached else { reviewPartial("末段未拼接"); return }
        preparingEditor = false
        guard let anchor = overlay?.captureAnchor, updateDocument() else {
            updateCaptureShortcuts()
            message = "无法显示长图，请继续捕获或重试"; return
        }
        let window = SelectionWindow(contentRect: anchor.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: CaptureRegionOverlay.level.rawValue + 1)
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.isReleasedWhenClosed = false; window.sharingType = .none; window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let workspace = ScrollingAnnotationWorkspace(frame: CGRect(origin: .zero, size: anchor.frame.size), document: document,
                                                    pixelScale: CGFloat(stitcher.width) / captureRect.width,
                                                    mode: .capture(frames: count, disposition: disposition, limitReached: limitReached,
                                                                   resume: { [weak self] in self?.resumeCapture() },
                                                                   pin: { [weak self] in self?.finish(as: $0) }),
                                                    complete: { [weak self] in self?.finish() },
                                                    cancel: { [weak self] in self?.returnToSelection() })
        window.contentView = workspace; editorWindow = window; toolbar?.orderOut(nil)
        updateCaptureShortcuts()
        if !synthetic { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(workspace.canvas)
    }
    private func closeEditor() {
        guard let window = editorWindow else { return }
        (window.contentView as? ScrollingAnnotationWorkspace)?.canvas.commitInlineTextEditing()
        document.hoveredID = nil
        window.close(); editorWindow = nil
    }
    func resumeCapture() {
        guard editorWindow != nil, !finishing else { return }
        closeEditor()
        toolbar?.orderFrontRegardless()
        if limitReached { updateCaptureShortcuts() } else { togglePause() }
    }
    func pinSelection(as disposition: CaptureDisposition) {
        guard document.editingTextID == nil else { return }
        finish(as: disposition)
    }
    func finish(as requested: CaptureDisposition? = nil, captureFinalFrame: Bool = true) {
        guard completion != nil, !finishing, !reviewingPartial else { return }
        if let requested {
            guard count > 0, !preparingEditor else { return }
            // An ordinary pin shortcut must never persist a temporary capture.
            originalDisposition = disposition
            if disposition != .temporaryPin { disposition = requested }
        }
        // While editing, export exactly the reviewed pixels, even if the target changed.
        if editorWindow != nil || limitReached { finishing = true; completeOutput(); return }
        finishing = true; finalSample = !captureFinalFrame
        updateCaptureShortcuts()
        message = "正在拼接最后一帧…"
        if processing { return }
        if captureFinalFrame { sampleFinalFrame() } else { completeOutput() }
    }
    private func sampleFinalFrame() {
        finalSample = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self, self.completion != nil, self.finishing else { return }
            if self.overlay?.captureAnchor == nil { self.completeOutput() } else { self.sample() }
        }
    }
    private func reviewPartial(_ reason: String) {
        finishing = false; preparingEditor = false; finalSample = false
        pauseCapture()
        reviewingPartial = true; needsRealignment = true
        message = reason; updateCaptureShortcuts()
    }
    func retryAlignment() {
        guard reviewingPartial, completion != nil else { return }
        if let originalDisposition { disposition = originalDisposition; self.originalDisposition = nil }
        reviewingPartial = false; resumeSampling()
        message = "请回滚至上次拼接位置，再缓慢向下滚动"
        updateCaptureShortcuts()
    }
    func exportConfirmedPart() {
        guard reviewingPartial, completion != nil else { return }
        finishing = true
        completeOutput()
    }
    private func completeOutput() {
        let output = editorWindow != nil || updateDocument() ? Output(document: document, frames: stitcher.count, disposition: disposition) : nil
        let callback = completion; completion = nil; close(); callback?(output)
    }
    func returnToSelection() {
        guard completion != nil else { return }
        guard let onReturnToSelection, displaySnapshot == NSScreen.screens.compactMap(\.captureGeometry) else {
            cancel(); return
        }
        completion = nil
        generation += 1
        close()
        onReturnToSelection()
    }
    func cancel() {
        let callback = completion; completion = nil; generation += 1
        let session = selectionSession; selectionSession = nil
        if let session = session { RegionSelector.shared.cancel(sessionID: session) }
        close(); callback?(nil)
    }
    private func close() {
        completion = nil; onReturnToSelection = nil
        activationObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        activationObservers.removeAll()
        updateCaptureShortcuts()
        timer?.invalidate(); timer = nil
        if editorWindow != nil {
            closeEditor()
            target?.activate(options: [.activateIgnoringOtherApps])
        }
        if let monitor = globalKeyMonitor { NSEvent.removeMonitor(monitor) }; globalKeyMonitor = nil
        if let monitor = localKeyMonitor { NSEvent.removeMonitor(monitor) }; localKeyMonitor = nil
        if let observer = screenObserver { NotificationCenter.default.removeObserver(observer) }; screenObserver = nil
        toolbar?.close(); toolbar = nil; overlay?.close(); overlay = nil
        targetWindows.removeAll()
    }
    struct CaptureWindowTarget {
        let pid: pid_t
        let bounds: CGRect
        var id: CGWindowID = kCGNullWindowID
    }
    static func targetPID(at point: CGPoint, windows: [CaptureWindowTarget]) -> pid_t? {
        windows.first { $0.bounds.contains(point) }?.pid
    }
    static func unobstructed(_ source: CaptureWindowTarget, in rect: CGRect, windows: [CaptureWindowTarget]) -> Bool {
        for window in windows {
            if window.pid == source.pid && window.id == source.id { return window.bounds.contains(rect) }
            if !window.bounds.intersection(rect).isEmpty { return false }
        }
        return false
    }
    static func visibleTargetWindows(below anchor: CGWindowID? = nil, display: CGRect? = nil) -> [CaptureWindowTarget] {
        let options: CGWindowListOption = anchor == nil ? .optionOnScreenOnly : .optionOnScreenBelowWindow
        guard let windows = CGWindowListCopyWindowInfo(options, anchor ?? kCGNullWindowID) as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let layer = window[kCGWindowLayer as String] as? Int32, layer != CGWindowLevelForKey(.cursorWindow),
                  anchor != nil || (pid != ProcessInfo.processInfo.processIdentifier && layer == 0),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let rawBounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: rawBounds) else { return nil }
            // The Dock also owns a transparent display-sized surface. Its visible bar
            // and menus have separate, smaller bounds and still count as obstructions.
            if bounds == display, layer == CGWindowLevelForKey(.dockWindow),
               NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock" { return nil }
            return CaptureWindowTarget(pid: pid, bounds: bounds, id: id)
        }
    }
    static func frame(_ image: CGImage) -> ScrollFrame? {
        guard image.width * image.height <= 80_000_000 else { return nil }
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let valid = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return true
        }
        return valid ? ScrollFrame(width: image.width, height: image.height, rgba: bytes) : nil
    }
    static func image(_ frame: ScrollFrame) -> NSImage? {
        guard let provider = CGDataProvider(data: Data(frame.rgba) as CFData),
              let image = CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: frame.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: frame.width, height: frame.height))
    }
    deinit { close() }
}

struct ScrollingCaptureHUD: View {
    @ObservedObject var controller: ScrollingCaptureController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var busy: Bool { controller.finishing || controller.preparingEditor }
    private var pinShortcut: String? {
        controller.registeredSpaceShortcut ? "空格" : controller.registeredPinShortcut ? "⌘T" : nil
    }
    private var completeTitle: String {
        let suffix = pinShortcut.map { " " + $0 } ?? ""
        switch controller.disposition {
        case .saveAndCopy: return controller.count > 1 ? "完成并复制" : "保存当前区域"
        case .pin: return "完成并贴图" + suffix
        case .temporaryPin: return "仅贴图" + suffix
        case .recognitionOnly: return "仅识别"
        }
    }
    private var partialAction: String {
        switch controller.disposition {
        case .saveAndCopy: return "保存并复制"
        case .pin: return "保存、复制并贴图"
        case .temporaryPin: return "仅贴图"
        case .recognitionOnly: return "仅识别"
        }
    }
    private var status: String {
        if controller.finishing { return "正在完成" }
        if controller.reviewingPartial { return controller.message }
        if controller.needsRealignment && !controller.paused { return "末段未拼接" }
        if controller.limitReached { return "已到上限" }
        if controller.paused { return "已暂停" }
        return controller.started ? "捕获中" : "准备中"
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.96))
                if let image = controller.preview {
                    Image(nsImage: image).resizable().scaledToFit().padding(3)
                        .id(controller.count)
                        .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                } else {
                    Image(systemName: "rectangle.dashed").font(.title2).foregroundColor(CaptureStyle.muted)
                }
            }.frame(width: 54, height: 68)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: controller.count)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(CaptureStyle.line))
                .overlay(alignment: .trailing) {
                    VStack(spacing: 2) {
                        ForEach(0..<min(10, controller.count), id: \.self) { _ in
                            Capsule().fill(controller.needsRealignment ? Color.orange : Color(CaptureStyle.selection))
                                .frame(width: 3, height: 4).transition(.scale(scale: 0.1, anchor: .top))
                        }
                        Spacer(minLength: 0)
                    }.padding(.vertical, 5).padding(.trailing, 2)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: controller.count)
                }
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(controller.paused || controller.needsRealignment ? Color.orange : Color(CaptureStyle.selection)).frame(width: 7, height: 7)
                    Text("长截图 · " + status).font(.system(size: 13, weight: .semibold))
                    if controller.count > 0 {
                        if !controller.reviewingPartial && controller.lastGrowth > 0 {
                            Text("+\(controller.lastGrowth) px")
                                .fontWeight(.semibold).monospacedDigit().foregroundColor(CaptureStyle.action)
                                .fixedSize().accessibilityLabel("上次新增 \(controller.lastGrowth) 像素")
                        }
                        Text(controller.reviewingPartial ? "已确认 \(controller.count) 段 · \(controller.height) px" :
                                controller.count == 1 ? "第 1 段 · \(controller.height) px" :
                                "已拼接 \(controller.count) 段 · \(controller.height) px")
                            .monospacedDigit().minimumScaleFactor(0.8).foregroundColor(CaptureStyle.muted)
                    }
                    Spacer(minLength: 0)
                    if controller.started && !controller.reviewingPartial {
                        if !controller.limitReached {
                            Button { controller.togglePause() } label: {
                                Label(controller.paused ? "继续" : "暂停", systemImage: controller.paused ? "play.fill" : "pause.fill")
                            }.disabled(busy)
                        }
                        Button { controller.annotate() } label: { Label("标注", systemImage: "pencil") }
                            .help("暂停捕获，查看并编辑已拼接的长图").disabled(busy)
                    }
                }.lineLimit(1).frame(height: 44)
                Rectangle().fill(CaptureStyle.line).frame(height: 1)
                HStack(spacing: 6) {
                    Text(controller.reviewingPartial ? "\(partialAction)预览中的内容" : controller.message)
                        .foregroundColor(controller.needsRealignment ? CaptureStyle.ink : CaptureStyle.muted).lineLimit(2)
                    Spacer(minLength: 0)
                    if controller.reviewingPartial {
                        Button("回滚继续") { controller.retryAlignment() }
                            .help("回滚到之前的拼接位置，再缓慢向下滚动")
                    } else if controller.started && controller.disposition != .temporaryPin {
                        TemporaryPinButton { controller.finish(as: .temporaryPin) }.disabled(busy)
                    }
                    if !controller.reviewingPartial && controller.started && controller.disposition == .saveAndCopy {
                        Button { controller.finish(as: .pin) } label: {
                            CapturePinLabel(shortcut: pinShortcut)
                        }.help("完成长截图并贴到屏幕" + (controller.registeredSpaceShortcut && controller.registeredPinShortcut
                            ? "（空格或 ⌘T）" : pinShortcut.map { " " + $0 } ?? "")).disabled(busy)
                        Rectangle().fill(CaptureStyle.line).frame(width: 1, height: 18)
                    }
                    Button { controller.returnToSelection() } label: {
                        HStack(spacing: 4) {
                            Label("返回选区", systemImage: "arrow.uturn.backward")
                            ShortcutBadge(keys: "Esc")
                        }
                    }
                        .help("返回原选区，放弃滚动追加的内容和这期间的标注（Esc）")
                    if controller.reviewingPartial {
                        Button("只导出已拼部分") { controller.exportConfirmedPart() }
                            .buttonStyle(CaptureButtonStyle(prominent: true))
                    } else if controller.started && controller.disposition == .saveAndCopy {
                        CaptureCopyButton(hint: completeTitle) { controller.finish() }.disabled(busy)
                    } else if controller.started {
                        Button { controller.finish() } label: {
                            Label(completeTitle, systemImage: "checkmark").frame(minWidth: 92)
                        }.buttonStyle(CaptureButtonStyle(prominent: true)).disabled(busy)
                    } else {
                        Button(controller.count == 0 && !controller.processing ? "重试" : "开始捕获") {
                            if controller.count == 0 { controller.retryFirstSample() } else { controller.begin() }
                        }.buttonStyle(CaptureButtonStyle(prominent: true)).disabled(controller.processing)
                    }
                }.frame(maxHeight: .infinity)
            }.font(.system(size: 12)).buttonStyle(CaptureButtonStyle()).labelStyle(CaptureLabelStyle())
        }.padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .capturePanel()
    }
}
