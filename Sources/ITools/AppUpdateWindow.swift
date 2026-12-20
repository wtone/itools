import AppKit
import SwiftUI
import IToolsCore

enum AppBuild {
    static let source = Bundle.main.object(forInfoDictionaryKey: "IToolsDevelopmentSource") as? String
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    static var title: String { title(for: version) }
    static func title(for version: String?) -> String {
        if let source { return "开发版 · " + source }
        return version.map { "v" + $0 } ?? "开发版"
    }
    static var updateVersion: String? { version == "0.0.0" ? nil : version }
}

@MainActor
final class AppUpdateWindow: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = AppUpdateWindow()

    enum Phase {
        case checking, noRelease, upToDate, development
        case available(AppUpdate), downloading(AppUpdate), ready(URL)
        case failed(String)
    }

    @Published private(set) var phase = Phase.checking
    private let client: GitHubUpdateClient
    private let version: String?
    private var task: Task<Void, Never>?
    private var window: NSWindow?

    init(client: GitHubUpdateClient = GitHubUpdateClient(),
         version: String? = AppBuild.updateVersion) {
        self.client = client
        self.version = version
    }

    var currentBuild: String {
        let chip = client.architecture.rawValue == "arm64" ? "Apple 芯片" : "Intel"
        return AppBuild.title(for: version) + "  ·  " + chip
    }

    func copyBuildInfo() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        if copyText("iTools \(currentBuild) (\(build)) · macOS \(system)") {
            NoticeCenter.shared.success("已复制版本信息")
        }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSWindow(contentViewController: NSHostingController(rootView: AppUpdateView(updater: self)))
        panel.title = "软件更新"
        panel.styleMask = [.titled, .closable]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        window = panel
        check()
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func check() {
        task?.cancel()
        guard let version else {
            phase = .development
            return
        }
        phase = .checking
        task = Task {
            do {
                let result = try await client.check(currentVersion: version)
                guard !Task.isCancelled else { return }
                switch result {
                case .noRelease: phase = .noRelease
                case .upToDate: phase = .upToDate
                case .available(let update): phase = .available(update)
                }
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
            }
        }
    }

    func download(_ update: AppUpdate) {
        guard case .available = phase else { return }
        phase = .downloading(update)
        task = Task {
            do {
                let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let dmg = try await client.download(update, into: downloads)
                guard !Task.isCancelled else { return }
                phase = .ready(dmg)
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
            }
        }
    }

    func openInstaller(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            phase = .failed("无法打开安装包。请在「下载」中查看文件，或重新检查更新。")
        }
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        task = nil
        window = nil
    }
}

extension AppUpdateWindow {
    static func verifyReleasePreview(destination: URL) throws {
        // Model the v0.19.1 example from the release guide without contacting GitHub or opening a DMG.
        let notes = """
            默认按 ⌃⌥空格打开快捷面板，点「编辑」就能把常用工具拖到第一排。升级会保留自定义排序。默认布局的第二项改为录屏。

            ## 下载和安装

            1. 从苹果菜单打开「关于本机」查看芯片。M 系列下载以 `arm64.dmg` 结尾的文件，Intel 选 `x86_64.dmg`。需 macOS 12 或更新版本。
            """
        let updater = AppUpdateWindow(version: "0.19.0")
        let update = AppUpdate(version: "0.19.1", notes: notes)!
        let example = destination.appendingPathComponent(update.fileName)
        for (name, phase) in [("available", Phase.available(update)), ("ready", Phase.ready(example))] {
            updater.phase = phase
            let preview = AppUpdateView(updater: updater).background(Color(nsColor: .windowBackgroundColor))
            try ShortcutSmokeChecks.export(preview, size: NSSize(width: 460, height: 332),
                                           name: "update-" + name, destination: destination)
        }
        print("PASS: rendered offline update summary and verified-installer guidance")
    }
}

private struct AppUpdateView: View {
    @ObservedObject var updater: AppUpdateWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("iTools").font(.title2.bold())
                    Text(updater.currentBuild).foregroundColor(.secondary)
                }
                Spacer()
                Link("所有版本 ↗", destination: GitHubUpdateClient.releasesURL)
            }
            Divider()
            switch updater.phase {
            case .checking: progress("正在检查 GitHub 上的正式版本…")
            case .development: message("开发版", detail: "当前源码没有对应的正式版本号，无法比较更新。可点「所有版本」查看正式版。")
            case .noRelease: message("暂时没有正式版本", detail: "正式发布后就能在这里下载。")
            case .upToDate: message("已是最新版本", detail: "目前没有比当前版本更新的正式版。")
            case .failed(let reason): message("更新未完成", detail: reason)
            case .available(let update):
                Text("发现新版本 v" + update.version).font(.headline)
                ScrollView {
                    Text(verbatim: update.notes.isEmpty ? "可在 GitHub 查看此版本的更新说明。" : update.notes)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }
                Text("下载后校验 SHA‑256。发布包使用临时签名，未经 Apple 公证，覆盖后可能需要重新授权。").font(.caption).foregroundColor(.secondary)
            case .downloading(let update):
                progress("正在下载并校验 " + update.fileName + "…")
            case .ready(let url):
                message("已下载并通过 SHA‑256 校验", detail: """
                    点「打开安装包」。右键点击菜单栏的「i」图标或监控数字，选择「退出 iTools」。只关闭窗口，旧版仍会运行。
                    将 iTools 拖到「应用程序」替换，再从那里打开。
                    发布包使用临时签名，替换后可能需要重新授权。若提示 Apple 无法验证，先点「完成」。
                    """)
                HStack(spacing: 16) {
                    Link("首次打开与授权图解 ↗", destination: URL(string: "https://wtone.github.io/itools/#install")!)
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.link)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                switch updater.phase {
                case .checking, .downloading:
                    Button("取消", action: updater.close).keyboardShortcut(.cancelAction)
                case .available(let update):
                    Button("稍后", action: updater.close).keyboardShortcut(.cancelAction)
                    Button("下载更新") { updater.download(update) }.keyboardShortcut(.defaultAction)
                case .ready(let url):
                    Button("关闭", action: updater.close).keyboardShortcut(.cancelAction)
                    Button("打开安装包") { updater.openInstaller(url) }.keyboardShortcut(.defaultAction)
                case .failed:
                    Button("关闭", action: updater.close).keyboardShortcut(.cancelAction)
                    Button("重新检查", action: updater.check).keyboardShortcut(.defaultAction)
                case .noRelease, .upToDate, .development:
                    Button("完成", action: updater.close).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22).frame(width: 460, height: 332, alignment: .topLeading)
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).foregroundColor(.secondary)
        }
    }

    private func message(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(detail).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
