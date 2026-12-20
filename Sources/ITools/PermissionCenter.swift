import AppKit
import SwiftUI
import AVFoundation
import ApplicationServices

// Check the current process each time; a switch for an older binary is not proof of access.
enum PermissionKind: String, Identifiable {
    case accessibility, screen, microphone, automation
    var id: String { rawValue }
    var title: String {
        switch self { case .accessibility: return "辅助功能"; case .screen: return "屏幕录制"
        case .microphone: return "麦克风"; case .automation: return "自动化" }
    }
    var systemTitle: String {
        if #available(macOS 14, *), self == .screen { return "录屏与系统录音" }
        return title
    }
    var pane: String {
        switch self { case .accessibility: return "Privacy_Accessibility"; case .screen: return "Privacy_ScreenCapture"
        case .microphone: return "Privacy_Microphone"; case .automation: return "Privacy_Automation" }
    }
    var englishTitle: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screen:
            if #available(macOS 14, *) { return "Screen & System Audio Recording" }
            return "Screen Recording"
        case .microphone: return "Microphone"
        case .automation: return "Automation"
        }
    }
}
private final class PermissionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct PermissionLocation {
    let application: URL
    let isInstaller: Bool

    init(application: URL, volume: URL?, name: String?, readOnly: Bool, applicationsLink: String?) {
        self.application = application
        // Match the read-only release image layout, not every app outside /Applications.
        isInstaller = readOnly && name?.hasPrefix("iTools ") == true && applicationsLink == "/Applications"
            && application.lastPathComponent == "iTools.app"
            && application.deletingLastPathComponent().standardizedFileURL.path == volume?.standardizedFileURL.path
    }

    static var current: Self {
        let app = Bundle.main.bundleURL
        let values = try? app.resourceValues(forKeys: [.volumeURLKey, .volumeIsReadOnlyKey, .volumeNameKey])
        let readOnly = values?.volumeIsReadOnly == true
        let link = app.deletingLastPathComponent().appendingPathComponent("Applications")
        let target = readOnly ? (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) : nil
        return Self(application: app, volume: values?.volume, name: values?.volumeName, readOnly: readOnly, applicationsLink: target)
    }
}

// Only reversible navigation and a new user-confirmed selection can follow a grant.
enum PermissionReturn: String {
    case select, text, capture, recording, audio, clipboard, layout, files, tools, lock

    var kind: PermissionKind {
        switch self {
        case .select, .text, .capture, .recording: return .screen
        case .audio: return .microphone
        default: return .accessibility
        }
    }
    var needsEventPosting: Bool {
        switch self {
        case .clipboard, .files, .lock: return true
        default: return false
        }
    }
    var operation: String {
        switch self {
        case .select: return "区域截图"
        case .text: return "屏幕文字识别"
        case .capture: return "截图"
        case .recording: return "录屏"
        case .audio: return "录音"
        case .clipboard: return "直接粘贴"
        case .layout: return "窗口布局"
        case .files: return "显示/不显示隐藏文件"
        case .lock: return "锁屏"
        case .tools: return "清洁屏幕 / 键盘"
        }
    }
    func button(english: Bool) -> String {
        if english {
            switch self {
            case .select: return "Continue selection"
            case .text: return "Select text on screen"
            case .capture: return "Back to screenshots"
            case .recording, .audio: return "Back to recording settings"
            case .clipboard: return "Open clipboard"
            case .layout: return "Back to window layouts"
            case .files: return "Back to Finder tools"
            case .tools, .lock: return "Open quick actions"
            }
        }
        switch self {
        case .select: return "继续框选截图"
        case .text: return "继续框选文字"
        case .capture: return "返回截图工具"
        case .recording, .audio: return "返回录制设置"
        case .clipboard: return "打开剪贴板"
        case .layout: return "返回窗口布局"
        case .files: return "返回访达工具"
        case .tools, .lock: return "打开快捷面板"
        }
    }
}

final class PermissionCenter: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = PermissionCenter()
    let signing = SigningDiagnostics()
    let location: PermissionLocation
    weak var shortcuts: ShortcutManager?
    @Published private(set) var accessibility = false
    @Published private(set) var eventPosting = false
    @Published private(set) var screen = false
    @Published private(set) var microphone = AVAuthorizationStatus.notDetermined
    @Published private(set) var kind = PermissionKind.accessibility
    @Published private(set) var operation = ""
    @Published private(set) var feedback = ""
    @Published private(set) var requestedStep: PermissionReturn?
    private var afterRestart = false
    var nextStep: PermissionReturn? {
        // System Settings might be frontmost after a restart. Never start a new selection there.
        if afterRestart && (requestedStep == .select || requestedStep == .text) { return .capture }
        return requestedStep
    }
    private var originalApp: NSRunningApplication?
    var onContinue: ((PermissionReturn, NSRunningApplication?) -> Void)?
    private(set) var visitingSettings = false {
        didSet {
            if !visitingSettings {
                dragPanel?.dismiss()
                dragPanel = nil
            }
        }
    }
    private(set) var dragPanel: PermissionDragPanel?
    private var panel: NSPanel?
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    var preparePresentation: (() -> Void)?
    var relaunch: (() -> Void)?
    // Replaced only by the own-window smoke check; it never asks the OS for access.
    var readStatus: () -> (Bool, Bool, Bool, AVAuthorizationStatus) = {
        (AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess(), AVCaptureDevice.authorizationStatus(for: .audio))
    }
    init(location: PermissionLocation = .current) {
        self.location = location
        super.init()
        refresh()
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.didReturnToApp()
        }
    }
    func refresh() {
        let wasAllowed = allowed
        let status = readStatus()
        accessibility = status.0; eventPosting = status.1; screen = status.2; microphone = status.3
        if !wasAllowed && allowed { feedback = "" }
    }
    var allowed: Bool {
        switch kind { case .accessibility: return accessibility && (nextStep?.needsEventPosting != true || eventPosting)
        case .screen: return screen; case .microphone: return microphone == .authorized; case .automation: return false }
    }
    private var needsAppInList: Bool {
        (kind == .screen && !screen) || (kind == .accessibility && !accessibility)
    }
    var reviewInstallation: Bool { location.isInstaller && needsAppInList }
    var canOpenSettingsDirectly: Bool { needsAppInList && !reviewInstallation }
    func didReturnToApp() {
        refresh()
        if visitingSettings {
            visitingSettings = false
            presentGuide()
        } else if panel?.isVisible == true { panel?.makeKeyAndOrderFront(nil) }
    }
    func prepare(_ kind: PermissionKind, operation: String, next: PermissionReturn?, afterRestart: Bool) {
        self.afterRestart = afterRestart
        requestedStep = next
        originalApp = nil
        visitingSettings = false
        self.kind = kind; self.operation = operation; feedback = ""; refresh()
    }
    func show(_ kind: PermissionKind, operation: String = "", next: PermissionReturn? = nil,
              afterRestart: Bool = false, openIfNeeded: Bool = false) {
        prepare(kind, operation: operation, next: next, afterRestart: afterRestart)
        if next != nil && !afterRestart { originalApp = AppFocus.shared.captureFrontmost() }
        if panel == nil {
            let window = PermissionPanel(contentRect: NSRect(origin: .zero, size: PermissionHelpView.size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "iTools · 权限与运行状态"; window.isReleasedWhenClosed = false
            window.isOpaque = false; window.backgroundColor = .clear
            window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.titlebarSeparatorStyle = .none
            window.level = .modalPanel; window.hidesOnDeactivate = true
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            window.contentView = NSHostingView(rootView: PermissionHelpView(center: self))
            panel = window
        }
        if openIfNeeded && canOpenSettingsDirectly { openSettings() }
        else { preparePresentation?(); presentGuide() }
    }
    private func presentGuide() {
        guard panel != nil else { return }
        if panel?.isVisible != true { panel?.center() }
        NSApp.activate(ignoringOtherApps: true); panel?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func continueTask() {
        refresh()
        guard allowed, let step = nextStep, step.kind == kind else { return }
        let target = originalApp
        close()
        onContinue?(step, target)
    }
    private func clearRequest() {
        visitingSettings = false; requestedStep = nil; originalApp = nil
        timer?.invalidate(); timer = nil
    }
    func close() { panel?.orderOut(nil); clearRequest() }
    func report(_ message: String) { feedback = message; panel?.makeKeyAndOrderFront(nil) }
    func windowWillClose(_ notification: Notification) { clearRequest() }
    func openSettings(requestScreen: () -> Void = { _ = CGRequestScreenCaptureAccess() },
                      open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        feedback = ""; preparePresentation?(); panel?.orderOut(nil)
        timer?.invalidate(); timer = nil
        // A system prompt may reactivate iTools before Settings has even opened.
        if kind == .screen && !screen {
            requestScreen()
            refresh()
            if screen { presentGuide(); return }
        }
        if kind == .microphone && microphone == .notDetermined {
            visitingSettings = true
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in DispatchQueue.main.async {
                if self?.visitingSettings == true && NSApp.isActive { self?.didReturnToApp() }
            } }
            return
        }
        visitingSettings = true
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + kind.pane)!
        guard open(url) else {
            feedback = Locale.preferredLanguages.first?.hasPrefix("en") == true
                ? "Could not open settings. Follow the steps above manually."
                : "未能打开系统设置。请按上方步骤手动进入「\(kind.systemTitle)」。"
            didReturnToApp()
            return
        }
        if visitingSettings, needsAppInList, Bundle.main.bundleURL.pathExtension == "app" {
            dragPanel = PermissionDragPanel(center: self)
            dragPanel?.followSettings()
        }
    }
    func checkAfterDrag() {
        didReturnToApp()
        if !allowed {
            feedback = Locale.preferredLanguages.first?.hasPrefix("en") == true
                ? "Access is still off. If the switch is on, restart iTools and check again."
                : "权限尚未生效。若开关已开，请重新打开 iTools 后再检测。"
        }
    }
    func revealApplication() {
        visitingSettings = true; panel?.orderOut(nil); timer?.invalidate(); timer = nil
        NSWorkspace.shared.activateFileViewerSelecting([location.application])
    }
    var windowForChecks: NSWindow? { panel }
    deinit { timer?.invalidate(); if let observer = observer { NotificationCenter.default.removeObserver(observer) } }
}
struct PermissionHelpView: View {
    static let size = CGSize(width: 560, height: 396)
    @ObservedObject var center: PermissionCenter
    var english = Locale.preferredLanguages.first?.hasPrefix("en") == true
    @State private var troubleshooting = false

    private func copy(_ zh: String, _ en: String) -> String { english ? en : zh }
    private var permission: String { english ? center.kind.englishTitle : center.kind.systemTitle }
    private var restricted: Bool { center.kind == .microphone && center.microphone == .restricted }
    var mainAction: String? {
        if center.reviewInstallation { return copy("在访达中显示", "Show in Finder") }
        if center.allowed, let next = center.nextStep { return next.button(english: english) }
        if restricted { return nil }
        if center.kind == .microphone && center.microphone == .notDetermined {
            return copy("请求麦克风权限", "Request microphone access")
        }
        return copy("打开系统设置", "Open System Settings")
    }

    private var purpose: String {
        if center.reviewInstallation {
            return copy("你正在从安装镜像运行 iTools。先安装再授权，避免给镜像中的副本授权。", "iTools is running from the disk image. Install it first so you grant access to the installed copy.")
        }
        if restricted { return copy("这台 Mac 限制了麦克风访问。请联系管理员。", "Microphone access is restricted. Contact your Mac administrator.") }
        switch center.kind {
        case .screen:
            switch center.requestedStep {
            case .select, .capture: return copy("截图需要读取屏幕画面，框选时无需打开麦克风。", "Screenshots need access to your display. The microphone can stay off.")
            case .text: return copy("屏幕取字需要读取你框选的画面。", "Text recognition needs to capture the area you select.")
            case .recording: return copy("录屏需要读取屏幕画面，录制声音可另行选择。", "Screen recording needs access to your display. Audio is optional.")
            default: return copy("截图、屏幕取字和录屏时，需要读取屏幕画面。", "Screenshots, on-screen text recognition and recording need display access.")
            }
        case .accessibility:
            switch center.nextStep {
            case .clipboard: return copy("直接粘贴需要向目标应用发送 ⌘V。", "Direct paste needs to send ⌘V to the target app.")
            case .files: return copy("切换隐藏文件显示需要向访达发送快捷键。", "Showing or hiding hidden files requires sending a shortcut to Finder.")
            case .lock: return copy("锁屏需要发送系统锁屏快捷键。", "Locking the screen requires sending the system shortcut.")
            case .tools: return copy("清洁模式需要暂时拦截按键，避免误操作。", "Cleaning mode temporarily blocks keys to prevent accidental input.")
            default: return copy("分屏和窗口布局需要移动其他应用的窗口或调整大小。", "Window layouts need to move or resize other apps’ windows.")
            }
        case .microphone: return copy("录音或录制带声音的视频时，需要访问所选的音频输入。", "Recording audio needs access to the selected input device.")
        case .automation: return copy("macOS 会按要控制的应用分别询问。只允许这次需要的操作。", "macOS asks separately for each app. Allow only the one you need.")
        }
    }

    var steps: [String] {
        if center.allowed || restricted { return [] }
        if center.reviewInstallation {
            return [
                copy("点「在访达中显示」，把 iTools.app 拖到「应用程序」。", "Click Show in Finder and drag iTools.app to Applications."),
                copy("右键点击菜单栏的「i」或监控数字，选择「退出 iTools」。", "Right-click the iTools icon or metrics in the menu bar and choose 退出 iTools (Quit)."),
                copy("在访达按 ⇧⌘A，打开「应用程序」里的 iTools，再使用刚才的功能并授权。", "In Finder, press ⇧⌘A and open iTools from Applications. Try the feature again to grant access.")
            ]
        }
        if center.kind == .microphone && center.microphone == .notDetermined {
            return [copy("点下方「请求麦克风权限」。", "Choose Request microphone access below."),
                    copy("在 macOS 弹窗中点「允许」，再回到 iTools。", "Choose Allow in the macOS prompt, then return to iTools.")]
        }
        let path: String
        if #available(macOS 13, *) {
            path = copy("系统设置 → 隐私与安全性 → ", "System Settings → Privacy & Security → ") + permission
        } else {
            path = copy("系统偏好设置 → 安全性与隐私 → 隐私 → ", "System Preferences → Security & Privacy → Privacy → ") + permission
        }
        let enable: String
        switch center.kind {
        case .screen:
            if #available(macOS 14, *) {
                enable = copy("在上方「录屏与系统录音」开启 iTools。没有时拖入悬浮图标，别选下方「仅系统录音」。", "Enable iTools in the top list. If missing, drag in the floating icon. Avoid System Audio Recording Only.")
            } else {
                enable = copy("在「屏幕录制」勾选 iTools。没有时拖入悬浮图标或点「＋」添加。", "Select iTools in Screen Recording. If missing, drag in the floating icon or click +.")
            }
        case .accessibility:
            if center.accessibility && center.nextStep?.needsEventPosting == true && !center.eventPosting {
                enable = copy("窗口控制已开启，但模拟按键未生效。确认 iTools 已开启，再重新打开应用。", "Window control is on, but keyboard events are unavailable. Check that iTools is enabled, then restart it.")
            } else {
                enable = copy("开启 iTools。列表里没有时，拖入悬浮图标或点「＋」添加。", "Enable iTools. If missing, drag in the floating icon or click + to add it.")
            }
        case .microphone:
            enable = copy("在麦克风列表中开启 iTools。", "Enable iTools in the Microphone list.")
        case .automation:
            return [path,
                    copy("展开 iTools。切换外观、Dock 或菜单栏需开启 System Events，清空废纸篓需开启访达。", "Expand iTools. Allow System Events for appearance, Dock or menu bar changes, or Finder to empty the Trash."),
                    copy("回到 iTools 手动重试。没有对应项目时，先使用一次该功能。", "Retry the action in iTools. If the app is missing, use the feature once to trigger the prompt.")]
        }
        return [path, enable, copy("按系统提示重新打开，或切回 iTools 自动检测。", "Reopen iTools if prompted, or return for an automatic check.")]
    }

    var hint: String? {
        if center.reviewInstallation { return nil }
        if center.allowed {
            if center.requestedStep == .text && center.nextStep == .capture {
                let action = "quick.ocr"
                let menu = copy("右键点击菜单栏的「i」或监控数字，选择「屏幕文字识别」。无需先保存截图。",
                                "Right-click the iTools icon or metrics in the menu bar and choose 屏幕文字识别 (Recognize Text). No saved screenshot is needed.")
                if let key = center.shortcuts?.hint(action) {
                    return copy("切回原窗口后按 \(key) 框选文字。也可以", "Switch back to the original window and press \(key) to select text. Alternatively, use the menu bar. ") + menu
                }
                let reason = center.shortcuts?.failures[action] == nil
                    ? copy("屏幕取字快捷键未设置。", "No shortcut is set. ")
                    : copy("屏幕取字快捷键冲突。", "The shortcut is in use. ")
                return reason + copy("切回原窗口后，", "Switch back to the original window. ") + menu
            }
            switch center.nextStep {
            case .select, .text: return copy("点下方按钮后，拖动选择要读取的区域。", "Continue below, then drag to select an area.")
            case .recording, .audio: return copy("返回设置后，请手动开始录制。", "Start recording manually when you return to settings.")
            case .clipboard: return copy("请重新选择要粘贴的条目。", "Select the item you want to paste again.")
            case .layout: return copy("先选中目标窗口，再使用分屏或布局。", "Select the target window before applying a layout.")
            case .some: return copy("回到工具后，请重新发起操作。", "Return to the tool and start the action again.")
            case nil: return copy("可在系统设置中更改这项授权，或关闭此窗口继续使用。", "Manage this permission in System Settings, or close the window to continue.")
            }
        }
        switch center.kind {
        case .screen: return copy("暂不授权也能打开已有图片进行标注或贴图。", "You can still open, annotate and pin existing images.")
        case .microphone: return copy("只录画面时，可在录制设置中关闭音频输入。", "For silent video, turn off audio input in recording settings.")
        case .accessibility where center.nextStep == .clipboard:
            return copy("也可单击条目复制，再到目标应用按 ⌘V。", "Or click an item to copy it and press ⌘V in the target app.")
        default: return nil
        }
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copy("核对当前运行的 iTools", "Check the running copy of iTools") + " · " + AppBuild.title).fontWeight(.semibold)
            Text(center.location.application.path).textSelection(.enabled).font(.system(size: 12, design: .monospaced))
            if !english {
                Text(center.signing.identity.kind.rawValue + " · " + center.signing.comparison.rawValue)
                    .foregroundColor(center.signing.comparison == .changed ? .orange : .secondary)
            }
            Text(copy("更新或移动应用后，旧授权可能失效。先重新打开 iTools。若仍未生效且列表有「−」和「＋」，可移除旧条目，重新添加上面的应用并开启。", "Access can change after updates or moves. Restart iTools first. If access is still off and the list has − and + buttons, remove the old entry, add this copy and enable it."))
            if center.kind == .accessibility {
                Text(copy("窗口控制 \(center.accessibility ? "已开启" : "未开启")  ·  模拟按键 \(center.eventPosting ? "已开启" : "未开启")",
                          "Window control \(center.accessibility ? "on" : "off")  ·  Keyboard events \(center.eventPosting ? "on" : "off")"))
                    .foregroundColor(.secondary)
            }
            HStack {
                Button(copy("在访达中显示此应用", "Show in Finder")) { center.revealApplication() }
                Button(copy("重新检测", "Check again")) { center.refresh() }
                if center.relaunch != nil {
                    Button(copy("重新打开 iTools", "Restart iTools")) { center.relaunch?() }
                }
            }.buttonStyle(ToolButtonStyle())
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 13) {
                InstrumentIcon(name: "hand.raised.fill", size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text(permission).font(.system(size: 21, weight: .semibold))
                    Text(purpose).foregroundColor(InterfaceStyle.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if troubleshooting && center.kind != .automation && !center.reviewInstallation {
                        recovery
                    } else {
                        if !steps.isEmpty {
                            VStack(alignment: .leading, spacing: 15) {
                                ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                                    HStack(alignment: .top, spacing: 11) {
                                        Text(String(index + 1)).font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(accent).frame(width: 22, height: 22)
                                            .background(accent.opacity(0.12), in: Circle())
                                        Text(text).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                                    }
                                }
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).instrumentSurface(radius: 12)
                        }
                        if let hint = hint {
                            Label(hint, systemImage: "lightbulb")
                                .foregroundColor(InterfaceStyle.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if center.allowed || restricted {
                VStack(spacing: 14) {
                    InstrumentIcon(name: restricted ? "lock.fill" : "checkmark", color: restricted ? InterfaceStyle.amber : InterfaceStyle.green, size: 54)
                    Text(permission + (restricted ? copy("访问受限", " restricted") : copy("已生效", " enabled")))
                        .font(.system(size: 21, weight: .semibold))
                    if restricted { Text(purpose) }
                    if let hint = hint { Text(hint).foregroundColor(InterfaceStyle.secondary) }
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                instructions
            }
            if !center.feedback.isEmpty { Text(center.feedback).foregroundColor(.red) }
            HStack(spacing: 12) {
                if center.reviewInstallation {
                    Button(copy("仍要打开系统设置", "Open System Settings anyway")) { center.openSettings() }.buttonStyle(.link)
                } else if !center.allowed && !restricted && center.kind != .automation {
                    Button(troubleshooting ? copy("返回授权步骤", "Back to steps") : copy("找不到应用或开关已开启？", "Missing or already enabled?")) {
                        troubleshooting.toggle()
                    }.buttonStyle(.link)
                }
                Spacer()
                Button(copy("关闭", "Close")) { center.close() }.keyboardShortcut(.cancelAction)
                if let title = mainAction {
                    if center.reviewInstallation {
                        Button(title) { center.revealApplication() }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("permission.reveal")
                    } else if center.allowed && center.nextStep != nil {
                        Button(title) { center.continueTask() }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("permission.continue")
                    } else {
                        Button(title) { center.openSettings() }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("permission.request")
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13)).padding(24).padding(.top, 10).frame(width: Self.size.width, height: Self.size.height)
        .background(FrostedBackground())
        .onChange(of: center.kind) { _ in troubleshooting = false }
        .onChange(of: center.nextStep) { _ in troubleshooting = false }
        .onChange(of: center.allowed) { _ in troubleshooting = false }
        .onDisappear { troubleshooting = false }
    }
}

enum Permissions {
    static var screen: Bool { PermissionCenter.shared.refresh(); return PermissionCenter.shared.screen }
    static var accessibility: Bool { PermissionCenter.shared.refresh(); return PermissionCenter.shared.accessibility }
    static func requireScreen(for task: PermissionReturn = .recording) -> Bool {
        if screen { return true }
        PermissionCenter.shared.show(.screen, operation: task.operation, next: task)
        return false
    }
    static func requireAccessibility(for task: PermissionReturn = .layout) -> Bool {
        if accessibility { return true }
        PermissionCenter.shared.show(.accessibility, operation: task.operation, next: task)
        return false
    }
    static func requireEventPosting(for task: PermissionReturn = .clipboard) -> Bool {
        let center = PermissionCenter.shared; center.refresh()
        if center.accessibility && center.eventPosting { return true }
        center.show(.accessibility, operation: task.operation, next: task); return false
    }
    static func open(_ pane: String) {
        guard let kind = [PermissionKind.accessibility, .screen, .microphone, .automation].first(where: { $0.pane == pane }) else { return }
        PermissionCenter.shared.show(kind)
    }
}
