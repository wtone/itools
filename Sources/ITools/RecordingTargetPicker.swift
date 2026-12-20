import SwiftUI
import AppKit

struct RecordingTargetSelection {
    var target: RecordingTarget?
    var query = ""
    private var chosen = false
    var allowsHover: Bool { !chosen && query.isEmpty }

    mutating func choose(_ choice: RecordingTarget) {
        target = choice
        chosen = true
    }
    mutating func modeChanged(to mode: RecordingMode) {
        chosen = false
        query = ""
        if mode == .audio || mode == .region || (mode == .window) != (target?.window != nil) { target = nil }
    }
    mutating func restore(_ previous: String?, from choices: [RecordingTarget]) {
        target = choices.first { $0.id == previous }
    }
}

struct RecordingTargetPicker: View {
    let mode: RecordingMode
    @Binding var selection: RecordingTargetSelection
    @State private var choices: [RecordingTarget] = []
    @State private var revision = 0
    private var query: String { selection.query }
    @State private var loading = false
    @State private var message: String?
    @State private var needsPermission = false
    @State private var rememberedWindow: String?
    private var matches: [RecordingTarget] {
        query.isEmpty ? choices : choices.filter { ($0.name + " " + $0.detail).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let results = matches
        return VStack(spacing: 10) {
            HStack(spacing: 9) {
                Text(mode == .display ? "选择一块屏幕" : "选择一个窗口").font(.system(size: 13, weight: .semibold)).fixedSize()
                if !choices.isEmpty {
                    Text("\(results.count)").font(.system(size: 11, weight: .medium)).foregroundColor(InterfaceStyle.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(.primary.opacity(0.06), in: Capsule())
                }
                if mode == .window, let selected = selection.target?.window {
                    Label(selected.title, systemImage: "checkmark.circle.fill")
                        .lineLimit(1).truncationMode(.middle).foregroundColor(accent).help(selected.title).layoutPriority(-1)
                } else if results.count > 3 {
                    Label("滚轮横向浏览", systemImage: "arrow.left.and.right")
                        .font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                }
                Spacer(minLength: 0)
                if mode == .window && !choices.isEmpty {
                    TextField("搜索应用或窗口", text: $selection.query).textFieldStyle(.roundedBorder).frame(width: 175)
                        .onChange(of: query) { _ in selection.target = nil; rememberedWindow = nil }
                }
                Button { revision += 1 } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    .disabled(loading).fixedSize().help("刷新可录制内容和缩略图")
            }.font(.system(size: 12)).controlSize(.small).frame(height: 24)
            ZStack {
                if loading {
                    ProgressView("正在获取可录制内容…").controlSize(.small)
                } else if results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: needsPermission ? "lock.shield" : mode.symbol).font(.system(size: 26))
                        Text(message ?? (query.isEmpty ? "没有可录制的窗口，请打开目标窗口后刷新。" : "没有匹配的窗口"))
                            .font(.system(size: 13))
                        if needsPermission {
                            Button("打开录屏权限设置…") { _ = Permissions.requireScreen(); revision += 1 }
                        }
                    }.foregroundColor(InterfaceStyle.secondary)
                } else {
                    RecordingTargetStrip(choices: results, selection: $selection, revision: revision)
                }
            }.frame(height: 166)
        }
        .task(id: revision) { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            revision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if needsPermission || mode == .window { revision += 1 }
        }
    }

    @MainActor private func refresh() async {
        let previous = selection.target?.id
        message = nil; needsPermission = false
        if mode == .display {
            choices = RecordingTarget.displays()
            if let previous, selection.target?.window == nil {
                selection.restore(previous, from: choices)
            } else if revision == 0 {
                selection.target = choices.first { $0.displayID == CGMainDisplayID() }
            }
            if choices.isEmpty { message = "没有连接的显示器" }
        } else {
            if let previous, selection.target?.window != nil { rememberedWindow = previous }
            selection.target = nil
            loading = true
            do {
                guard #available(macOS 12.3, *) else { throw UserFacingError("应用窗口录制需要 macOS 12.3 或更高版本。") }
                guard !ProcessInfo.processInfo.arguments.contains("--smoke-test"), CGPreflightScreenCaptureAccess() else {
                    needsPermission = true
                    throw UserFacingError("允许屏幕录制后，即可查看可录制的应用窗口。")
                }
                let windows = try await RecordingWindowSource.available()
                guard !Task.isCancelled else { return }
                choices = windows.compactMap(RecordingTarget.application)
                selection.restore(rememberedWindow, from: matches)
            } catch {
                guard !Task.isCancelled else { return }
                selection.target = nil; choices = []; message = error.localizedDescription
            }
            rememberedWindow = nil; loading = false
        }
    }
}

struct RecordingTargetStrip: View {
    let choices: [RecordingTarget]
    @Binding var selection: RecordingTargetSelection
    private var target: RecordingTarget? { selection.target }
    let revision: Int
    @State private var host = RecordingPreviewHost.Anchor()

    var body: some View {
        GeometryReader { geometry in
            let gap: CGFloat = 12
            let columns = CGFloat(max(1, min(3, choices.count)))
            let column = floor((geometry.size.width + gap) / columns) - gap
            let width = max(206, choices.first?.window == nil ? column : min(column, 252))
            let overflow = (width + gap) * CGFloat(choices.count) - gap > geometry.size.width
            ScrollViewReader { proxy in
                GlassScrollView(.horizontal, showsIndicators: overflow, softIndicators: true, horizontalWheel: overflow) {
                    LazyHStack(spacing: gap) {
                        ForEach(choices) { choice in
                            RecordingTargetTile(choice: choice, selected: target?.id == choice.id, revision: revision, host: host) {
                                selection.choose(choice)
                            }
                            .frame(width: width, height: overflow ? 150 : 166)
                            .id(choice.id)
                        }
                    }
                }
                .onAppear { if let id = target?.id { proxy.scrollTo(id, anchor: .center) } }
                .onChange(of: choices.map(\.id)) { ids in
                    if let id = target?.id, ids.contains(id) { proxy.scrollTo(id, anchor: .center) }
                    else if let first = ids.first { proxy.scrollTo(first, anchor: .leading) }
                }
                .onChange(of: target?.id) { id in if let id { proxy.scrollTo(id) } }
            }
        }.background(RecordingPreviewHost(anchor: host))
    }
}

// Both the main page and the standalone recording panel can host the picker.
private struct RecordingPreviewHost: NSViewRepresentable {
    final class Anchor { weak var view: NSView? }
    let anchor: Anchor
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

private struct RecordingTargetTile: View {
    let choice: RecordingTarget
    let selected: Bool
    let revision: Int
    let host: RecordingPreviewHost.Anchor
    let select: () -> Void
    @State private var preview: CGImage?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button(action: select) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.045))
                    if let preview {
                        Image(decorative: preview, scale: 1).resizable().interpolation(.high).scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 2).padding(6)
                    } else {
                        Image(systemName: choice.window == nil ? "display" : "macwindow")
                            .font(.system(size: 38, weight: .light)).foregroundColor(accent)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 9) {
                    if let window = choice.window, let icon = NSRunningApplication(processIdentifier: window.pid)?.icon {
                        Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(choice.name).font(.system(size: 13, weight: .semibold))
                        Text(choice.detail).font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 18))
                        .foregroundColor(selected ? accent : InterfaceStyle.secondary.opacity(0.55))
                }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
            }
            .padding(9).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(selected ? accent.opacity(0.075) : InterfaceStyle.raised.opacity(0.45), in: shape)
            .overlay(shape.strokeBorder(selected ? accent : hovered ? accent.opacity(0.6) :
                                            InterfaceStyle.border.opacity(0.55), lineWidth: selected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: selected)
        .help(choice.name + " · " + choice.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: revision) {
            preview = nil
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, let panel = host.view?.window, panel.isVisible, panel.windowNumber > 0 else { return }
            let image = await choice.thumbnail(below: CGWindowID(panel.windowNumber))
            if !Task.isCancelled { preview = image }
        }
        .onDisappear { preview = nil }
    }
}
