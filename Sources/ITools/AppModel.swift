import AppKit
import SwiftUI
import Combine
import IToolsCore

enum ToolPage: String, CaseIterable, Identifiable {
    case overview = "总览", capture = "截图与标注", recording = "录屏与录音", clipboard = "剪贴板与短语"
    case files = "访达与文件", utilities = "窗口与效率", monitor = "系统状态", settings = "设置"
    var id: String { rawValue }
    // Keep existing user-assigned page shortcuts when splitting the old combined workspace.
    var shortcutID: String { self == .capture ? "page.截图与录制" : "page." + rawValue }
    var overviewAction: QuickAction? {
        switch self {
        case .capture: return .screenshot
        case .recording: return .recording
        case .clipboard: return .clipboard
        case .utilities: return .splitScreen
        case .overview, .files, .monitor, .settings: return nil
        }
    }
    var overviewTitle: String { self == .utilities ? "分屏" : title }
    var title: String {
        switch self {
        case .overview, .monitor, .settings: return rawValue
        case .capture: return "截图"
        case .recording: return "录屏"
        case .clipboard: return "剪贴板"
        case .files: return "超级右键"
        case .utilities: return "分屏与效率"
        }
    }
    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"; case .capture: return "viewfinder"; case .clipboard: return "doc.on.clipboard"
        case .recording: return "record.circle"
        case .files: return "folder"; case .monitor: return "waveform.path.ecg"; case .utilities: return "rectangle.3.offgrid"
        case .settings: return "gearshape"
        }
    }
    var subtitle: String {
        switch self {
        case .overview: return "截图、录屏、剪贴板和分屏，随时从菜单栏打开。"
        case .capture: return "截图、标注、贴图，也可以直接提取文字。"
        case .recording: return "选好录制内容和声音，录完即可预览、裁剪或转成 GIF。"
        case .clipboard: return "复制过的内容，需要时找得到。"
        case .files: return "新建、整理与快速打开，少走几层文件夹。"
        case .monitor: return "看看这台 Mac 此刻的工作状态。"
        case .utilities: return "排列窗口、保持唤醒，或直接打开下方的效率工具。"
        case .settings: return "只运行需要的功能，按需授予系统权限。"
        }
    }
}
final class AppModel: ObservableObject {
    @Published var page: ToolPage = .overview
    @Published private(set) var clipboardHistoryHidden = false
    @Published var practicingPin = ProcessInfo.processInfo.arguments.contains("--smoke-test") ||
        !UserDefaults.standard.bool(forKey: "overview.pinLessonCompleted")
    @Published var captureEnabled = true { didSet { UserDefaults.standard.set(captureEnabled, forKey: "capture.enabled") } }
    @Published var recordingEnabled = true { didSet { UserDefaults.standard.set(recordingEnabled, forKey: "recording.enabled") } }
    @Published var filesEnabled = true {
        didSet {
            UserDefaults.standard.set(filesEnabled, forKey: "files.enabled")
            if !filesEnabled { finderMenu.cancelVerification() }
        }
    }
    let clipboard = ClipboardService()
    let clipboardPanel = ClipboardPanelPreferences(persist: !ProcessInfo.processInfo.arguments.contains("--smoke-test"))
    lazy var shortcuts = ShortcutManager()
    @Published var utilityAnchor = ""
    @Published var requestedSettingsTopic: SettingsTopic?
    let capture = CaptureService()
    let recorder = RecordingService()
    let monitor = MonitorService()
    let menuBar = MenuBarPreferences(persistChanges: !ProcessInfo.processInfo.arguments.contains("--smoke-test"))
    let quickPanel = QuickPanelPreferences(persist: !ProcessInfo.processInfo.arguments.contains("--smoke-test"))
    let quickSystem = QuickSystemService()
    let cleaning = CleaningService()
    let files = FileService()
    let finderMenu = FinderMenuPreferences(persist: !ProcessInfo.processInfo.arguments.contains("--smoke-test"))
    let loginItem = LoginItemController()
    let windows: WindowService
    let awake = AwakeService()
    var showWindow: (() -> Void)?
    var showClipboard: ((Bool) -> Void)?
    var toggleRecordingPanel: (() -> Void)?
    var clipboardSelectionAction: ((String) -> Void)?
    var showGuide: (() -> Void)?
    var showShortcutSettings: ((ShortcutCategory?) -> Void)?
    var showShortcutConflicts: (() -> Void)?
    var resetMenuBarPosition: (() -> Void)?
    var showToolbox: (() -> Void)?
    var performQuickAction: ((QuickAction) -> Void)?
    init(windows: WindowService = WindowService(), captureEnabled: Bool = UserDefaults.standard.object(forKey: "capture.enabled") as? Bool ?? true) {
        self.windows = windows
        windows.layoutShortcut = { [weak self] layout in
            let action = QuickAction.allCases.first { $0.windowLayout == layout }
            return self?.shortcuts.hint(action.map { "quick." + $0.rawValue } ?? "window." + layout.rawValue)
        }
        self.captureEnabled = captureEnabled
        recordingEnabled = UserDefaults.standard.object(forKey: "recording.enabled") as? Bool ?? captureEnabled
        if UserDefaults.standard.object(forKey: "recording.enabled") == nil && !ProcessInfo.processInfo.arguments.contains("--smoke-test") {
            UserDefaults.standard.set(recordingEnabled, forKey: "recording.enabled")
        }
        recorder.shortcut = { [weak self] in self?.shortcuts.hint($0) }
        recorder.showRecovery = { [weak self] in self?.navigate(.recording) }
        filesEnabled = UserDefaults.standard.object(forKey: "files.enabled") as? Bool ?? true
        capture.onShow = { [weak self] in self?.navigate(.capture) }
    }
    func selectPage(_ target: ToolPage, onHover: Bool = false) {
        guard !onHover || page != target else { return }
        let hideHistory = onHover && target == .clipboard && !clipboard.showingSnippets
        if clipboardHistoryHidden != hideHistory { clipboardHistoryHidden = hideHistory }
        if page != target { page = target }
    }
    func navigate(_ page: ToolPage) {
        selectPage(page); showWindow?()
    }
    func showHistoryRules() {
        requestedSettingsTopic = .history
        navigate(.settings)
    }
    func showPermissions() {
        requestedSettingsTopic = .access
        navigate(.settings)
    }
    func start() { _ = AppFocus.shared; clipboard.start(); monitor.start() }
    func stop() {
        finderMenu.cancelVerification()
        cleaning.stop(); quickSystem.removeDesktopCover(); clipboard.stop(); clipboard.flush(); monitor.stop(); awake.stop(); shortcuts.stop()
    }
    func requireCaptureModule(offerSettings: () -> Bool = { true }) -> Bool {
        guard !captureEnabled else { return true }
        if offerSettings() {
            requestedSettingsTopic = .modules
            navigate(.settings)
            NoticeCenter.shared.success("请先启用截图与标注")
        }
        return false
    }

    func openExternalImage(_ file: URL, offerSettings: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "截图与标注已关闭"
        alert.informativeText = "请在设置中启用「截图与标注」，然后重新打开图片。打开本地图片无需录屏权限。"
        alert.addButton(withTitle: "前往设置")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }, decide: () -> CaptureService.ReplacementChoice = { CaptureService.confirmReplacement() }) {
        guard file.isFileURL, requireCaptureModule(offerSettings: offerSettings) else { return }
        capture.openImage(file, decide: decide)
    }

    func takeScreenshot(ocr: Bool = false) {
        guard requireCaptureModule() else { return }
        capture.capture(ocr: ocr)
    }
}
