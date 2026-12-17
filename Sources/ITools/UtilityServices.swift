import AppKit
import SwiftUI
import IOKit.pwr_mgt
import IToolsCore

final class WindowService {
    private var history: [(AXUIElement, CGRect)] = []
    private let application: () -> NSRunningApplication?
    private(set) lazy var landing = WindowLayoutPreview(application: application)
    private(set) lazy var undo = WindowLayoutUndoPanel()
    init(application: @escaping () -> NSRunningApplication? = { AppFocus.shared.captureFrontmost() }) {
        self.application = application
    }

    func preview(_ layout: WindowLayout?) { landing.request(layout) }
    func cancelPreview() { landing.cancel() }

    private static func check(_ result: AXError, fallback: String) throws {
        guard result != .success else { return }
        if result == .apiDisabled { throw WindowPermissionPending() }
        if result == .cannotComplete { throw UserFacingError("目标应用暂时没有响应窗口控制。请关闭它的对话框、点选目标窗口后再试。") }
        throw UserFacingError(fallback + "（系统代码 \(result.rawValue)）")
    }
    private struct WindowPermissionPending: Error {}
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
            throw UserFacingError("目标窗口处于系统全屏模式。请先退出全屏，再使用窗口布局。")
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
    private func set(_ window: AXUIElement, frame: CGRect) throws {
        var point = frame.origin; var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &point), let dimensions = AXValueCreate(.cgSize, &size) else { return }
        // Size first permits moving a previously maximized window to a smaller display.
        let s = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        let p = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let finalSize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions)
        try Self.check(p, fallback: "该窗口不支持调整位置")
        try Self.check(finalSize == .success ? finalSize : s, fallback: "该窗口不支持调整尺寸，可能有固定大小限制")
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
    func apply(_ layout: WindowLayout) {
        let previewed = landing.target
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
            let proposed = display.frame(for: layout)
            try set(window, frame: proposed)
            history.append((window, old)); history = Array(history.suffix(20))
            let actual = try? Self.frame(window)
            let limited = actual.map { abs($0.width - proposed.width) > 2 || abs($0.height - proposed.height) > 2 } ?? false
            let message = limited ? "应用限制了窗口大小" : "窗口已调整为" + layout.title
            NoticeCenter.shared.success(message)
            undo.show(message, in: display.visible) { [weak self] in self?.restore() }
        } catch is WindowPermissionPending { PermissionCenter.shared.show(.accessibility, operation: "窗口布局", next: .layout) }
        catch { NoticeCenter.shared.report(error) }
    }
    func restore() {
        cancelPreview()
        guard let last = history.last else { NoticeCenter.shared.success("还没有可还原的窗口布局"); return }
        guard Permissions.requireAccessibility() else { return }
        do { try set(last.0, frame: last.1); history.removeLast(); undo.dismiss(); NoticeCenter.shared.success("已还原窗口") }
        catch is WindowPermissionPending { PermissionCenter.shared.show(.accessibility, operation: "窗口布局", next: .layout) }
        catch { NoticeCenter.shared.report(error) }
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
