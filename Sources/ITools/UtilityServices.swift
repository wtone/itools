import AppKit
import SwiftUI
import IOKit.pwr_mgt
import IToolsCore

final class WindowService {
    struct LayoutChange {
        let id = UUID()
        let target: AXUIElement
        let original: CGRect
    }
    private var history: [LayoutChange] = []
    private let application: () -> NSRunningApplication?
    private(set) lazy var landing = WindowLayoutPreview(application: application)
    private(set) lazy var undo = WindowLayoutUndoPanel()
    private(set) var picker: WindowLayoutPicker?
    var layoutShortcut: (WindowLayout) -> String? = { _ in nil }
    private var pendingPicker: UUID?
    init(application: @escaping () -> NSRunningApplication? = { AppFocus.shared.captureFrontmost() }) {
        self.application = application
    }

    func preview(_ layout: WindowLayout?) { landing.request(layout) }
    func cancelPreview() { landing.cancel() }

    func showLayoutPicker() {
        cancelPreview()
        if picker != nil || pendingPicker != nil { dismissPicker(); return }
        guard Permissions.requireAccessibility() else { return }
        guard let app = application(), !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            showLayoutProblem("请先选中要分屏的应用窗口。")
            return
        }
        undo.dismiss()
        let token = UUID(), pid = app.processIdentifier
        pendingPicker = token
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result {
                let window = try Self.current(pid: pid, timeout: 0.35)
                let frame = try Self.frame(window)
                var title: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                return (window, frame, WindowLayoutSnapshot.image(pid: pid, frame: frame, title: title as? String))
            }
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                guard let self, self.pendingPicker == token else { return }
                self.pendingPicker = nil
                guard !app.isTerminated, self.application()?.processIdentifier == pid else { return }
                do {
                    let (target, frame, image) = try result.get()
                    guard let display = WindowLayoutDisplay(containing: frame), !frame.isEmpty else {
                        throw UserFacingError("请先选中要分屏的应用窗口。")
                    }
                    let panel = WindowLayoutPicker(app: app, display: display, original: frame, snapshot: image,
                                                   shortcut: self.layoutShortcut)
                    self.picker = panel
                    panel.onFinish = { [weak self, weak panel] layout in
                        guard let self, self.picker === panel else { return }
                        self.dismissPicker()
                        if let layout { self.apply(layout, selection: (target, display.visible)) }
                    }
                    panel.present()
                } catch is WindowPermissionPending {
                    PermissionCenter.shared.show(.accessibility, operation: "窗口分屏", next: .layout)
                } catch { self.showLayoutProblem(error.localizedDescription) }
            }
        }
    }

    private func dismissPicker() {
        pendingPicker = nil
        picker?.onFinish = nil
        picker?.close()
        picker = nil
    }

    private func showLayoutProblem(_ message: String, in frame: CGRect? = nil) {
        let display = NSScreen.screens.first { $0.visibleFrame == frame } ?? NSScreen.main ?? NSScreen.screens.first
        if let display { undo.show(message, in: display.visibleFrame) }
        NoticeCenter.shared.success(message)
    }

    func layoutFailed(_ error: Error, in frame: CGRect? = nil, requestAccess: () -> Void = {
        PermissionCenter.shared.show(.accessibility, operation: "窗口布局", next: .layout)
    }) {
        if error is WindowPermissionPending { requestAccess() }
        else { showLayoutProblem(error.localizedDescription, in: frame) }
    }

    static func check(_ result: AXError, fallback: String) throws {
        guard result != .success else { return }
        if result == .apiDisabled { throw WindowPermissionPending() }
        if result == .invalidUIElement { throw ClosedWindow() }
        if result == .cannotComplete { throw UserFacingError("目标应用暂时没有响应窗口控制。请关闭它的对话框、点选目标窗口后再试。") }
        throw UserFacingError(fallback + "（系统代码 \(result.rawValue)）")
    }
    private struct WindowPermissionPending: Error {}
    private struct ClosedWindow: LocalizedError {
        var errorDescription: String? { "目标窗口已关闭，请重新选择窗口。" }
    }
    enum Placement { case matched, limited, unconfirmed }
    static func placement(_ actual: CGRect?, expected: CGRect) -> Placement {
        guard let actual else { return .unconfirmed }
        return abs(actual.minX - expected.minX) <= 2 && abs(actual.minY - expected.minY) <= 2
            && abs(actual.width - expected.width) <= 2 && abs(actual.height - expected.height) <= 2 ? .matched : .limited
    }
    static let fullScreenError = UserFacingError("目标窗口处于系统全屏模式。请先退出全屏，再使用窗口布局。")
    static func current(pid: pid_t, timeout: Float = 1) throws -> AXUIElement {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, timeout)
        var value: CFTypeRef?
        var result = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &value)
        if result == .noValue || result == .attributeUnsupported {
            result = AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &value)
        }
        try check(result, fallback: "当前应用没有可调整的窗口")
        guard let value = value, CFGetTypeID(value) == AXUIElementGetTypeID() else { throw UserFacingError("请先在目标应用中打开一个窗口。") }
        let window = unsafeBitCast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(window, timeout)
        var fullScreen: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullScreen) == .success, (fullScreen as? Bool) == true {
            throw fullScreenError
        }
        return window
    }
    static func frame(_ window: AXUIElement) throws -> CGRect {
        var p: CFTypeRef?; var s: CFTypeRef?
        try check(AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &p), fallback: "无法读取窗口位置")
        try check(AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &s), fallback: "无法读取窗口尺寸")
        guard let p = p, let s = s, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { throw UserFacingError("窗口不支持标准尺寸属性。") }
        var point = CGPoint.zero; var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &point), AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { throw UserFacingError("窗口不支持标准尺寸属性。") }
        return CGRect(origin: point, size: size)
    }
    private static func set(_ window: AXUIElement, frame: CGRect) throws {
        var point = frame.origin; var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &point), let dimensions = AXValueCreate(.cgSize, &size) else {
            throw UserFacingError("无法设置窗口尺寸。")
        }
        // Size first permits moving a previously maximized window to a smaller display.
        let s = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        if s == .invalidUIElement || s == .apiDisabled || s == .cannotComplete {
            try check(s, fallback: "无法设置窗口尺寸")
        }
        let p = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        try check(p, fallback: "该窗口不支持调整位置")
        let finalSize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        try Self.check(finalSize, fallback: "该窗口不支持调整尺寸，可能有固定大小限制")
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
    func apply(_ layout: WindowLayout, selection: (target: AXUIElement, display: CGRect)? = nil) {
        if selection == nil, let picker { picker.onFinish?(layout); return }
        let previewed = selection?.target ?? landing.target
        dismissPicker()
        cancelPreview()
        guard Permissions.requireAccessibility() else { return }
        do {
            guard let app = application(), !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                throw UserFacingError("请先选中要调整的应用窗口，再从菜单栏或快捷键操作。")
            }
            let window = try Self.current(pid: app.processIdentifier)
            if let previewed, !CFEqual(previewed, window) { throw UserFacingError("目标窗口已切换，请重新选择布局。") }
            let old = try Self.frame(window)
            guard let display = WindowLayoutDisplay(containing: old) else { return }
            if let selection, selection.display != display.visible {
                throw UserFacingError("目标窗口已换到其他显示器，请重新选择布局。")
            }
            let proposed = display.frame(for: layout)
            // Even a failed resize can leave the position changed, or vice versa.
            let write = Result { try Self.set(window, frame: proposed) }
            let actual = try? Self.frame(window)
            let change = LayoutChange(target: window, original: old)
            if actual != old {
                history.append(change)
                history = Array(history.suffix(20))
            }
            try write.get()
            if selection != nil && !app.isActive { app.activate(options: .activateIgnoringOtherApps) }
            let message: String
            switch Self.placement(actual, expected: proposed) {
            case .matched: message = "窗口已调整为" + layout.title
            case .limited: message = "应用限制了窗口位置或大小"
            case .unconfirmed: message = "窗口位置和大小待确认"
            }
            NoticeCenter.shared.success(message)
            if actual != old { undo.show(message, in: display.visible) { [weak self, id = change.id] in self?.restore(operation: id) } }
            else { undo.dismiss() }
        } catch { layoutFailed(error, in: selection?.display) }
    }

    struct OffscreenRestore: Error {}
    static func restoreFrame(_ original: CGRect, visible: [CGRect], moveTo screen: CGRect?) throws -> CGRect {
        if visible.contains(where: { !$0.intersection(original).isEmpty }) { return original }
        guard let screen, !screen.isEmpty, visible.contains(screen) else { throw OffscreenRestore() }
        let width = min(original.width, screen.width), height = min(original.height, screen.height)
        return CGRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
    }

    static func restoreLast(_ history: inout [LayoutChange], operation: UUID? = nil,
                            apply: (AXUIElement, CGRect) throws -> Placement) throws -> Placement? {
        while let change = history.last {
            if let operation, change.id != operation { return nil }
            do {
                let result = try apply(change.target, change.original)
                if result == .matched { history.removeLast() }
                return result
            } catch is ClosedWindow {
                history.removeLast()
                if operation != nil { return nil }
            }
        }
        return nil
    }
    func restore() { restore(operation: nil) }
    private func restore(operation: UUID?, moveToCurrent: Bool = false) {
        dismissPicker()
        cancelPreview()
        guard operation != nil || !history.isEmpty else { NoticeCenter.shared.success("还没有可还原的窗口布局"); return }
        guard Permissions.requireAccessibility() else { return }
        let screens = NSScreen.screens
        guard let primary = screens.first else { showLayoutProblem("暂时没有可用屏幕，请稍后再试。"); return }
        let current = (moveToCurrent ? undo.screen : NSScreen.main) ?? primary
        let visible = screens.map { WindowLayoutDisplay.accessibilityFrame($0.visibleFrame, primaryTop: primary.frame.maxY) }
        let fallback = moveToCurrent ? WindowLayoutDisplay.accessibilityFrame(current.visibleFrame, primaryTop: primary.frame.maxY) : nil
        do {
            let result = try Self.restoreLast(&history, operation: operation) { target, original in
                let actual = try Self.frame(target)
                let destination = try Self.restoreFrame(original, visible: visible, moveTo: fallback)
                if Self.placement(actual, expected: destination) == .matched { return .matched }
                try Self.set(target, frame: destination)
                return Self.placement(try? Self.frame(target), expected: destination)
            }
            switch result {
            case .matched: undo.dismiss(); NoticeCenter.shared.success("已还原窗口")
            case .limited: throw UserFacingError("应用限制了窗口位置或大小，尚未完全还原，可重试。")
            case .unconfirmed: throw UserFacingError("窗口还原结果待确认，可重试。")
            case nil:
                if operation != nil { showLayoutProblem("本次撤回已失效，窗口已关闭或记录已变化。", in: undo.screen?.visibleFrame) }
                else { undo.dismiss(); NoticeCenter.shared.success("原窗口已关闭，没有其他可还原的窗口") }
            }
        } catch is OffscreenRestore {
            guard let id = history.last?.id else { return }
            // Bind the choice to this one record. Waiting or dismissing must leave it available for reconnection.
            undo.show("原位置已不在可见区域", in: current.visibleFrame, offerMove: true) { [weak self] in
                self?.restore(operation: id, moveToCurrent: true)
            }
        } catch { layoutFailed(error) }
    }
}
final class AwakeService: ObservableObject {
    @Published var active = false
    @Published var until: Date?
    @Published private(set) var keepsDisplay = false
    private var assertion: IOPMAssertionID = 0
    private var displayAssertion: IOPMAssertionID = 0
    private var timer: Timer?
    func start(minutes: Int, keepDisplay: Bool) {
        stop()
        let type = kIOPMAssertionTypePreventUserIdleSystemSleep
        let code = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "iTools 用户启动的防休眠会话" as CFString, &assertion)
        guard code == kIOReturnSuccess else { NoticeCenter.shared.report(UserFacingError("无法启动防休眠，系统返回 \(code)。")); return }
        active = true; until = minutes > 0 ? Date().addingTimeInterval(Double(minutes)*60) : nil
        if keepDisplay { setDisplayAwake(true) }
        if minutes > 0 {
            let expiry = Timer(timeInterval: Double(minutes)*60, repeats: false) { [weak self] _ in self?.stop() }
            timer = expiry; RunLoop.main.add(expiry, forMode: .common)
        }
    }
    var deadlineLabel: String {
        until.map { "至 " + $0.formatted(date: .omitted, time: .shortened) } ?? "直到关闭"
    }
    func setDisplayAwake(_ enabled: Bool) {
        guard active, enabled != keepsDisplay else { return }
        let result: IOReturn
        if enabled {
            result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "iTools 保持亮屏" as CFString, &displayAssertion)
        } else {
            result = IOPMAssertionRelease(displayAssertion)
        }
        guard result == kIOReturnSuccess else {
            NoticeCenter.shared.report(UserFacingError("切换亮屏失败，防休眠仍在运行。系统返回 \(result)。"))
            return
        }
        if !enabled { displayAssertion = 0 }
        keepsDisplay = enabled
    }
    func stop() { timer?.invalidate(); timer = nil; if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }; if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion); displayAssertion = 0 }; active = false; until = nil; keepsDisplay = false }
    deinit { if assertion != 0 { IOPMAssertionRelease(assertion) }; if displayAssertion != 0 { IOPMAssertionRelease(displayAssertion) } }
}
