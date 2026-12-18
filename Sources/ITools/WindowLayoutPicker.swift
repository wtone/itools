import AppKit
import Carbon.HIToolbox
import SwiftUI
import IToolsCore

private extension WindowLayout {
    var pickerKey: String {
        switch self {
        case .left: return "1"
        case .right: return "2"
        case .topLeft: return "3"
        case .topRight: return "4"
        case .bottomLeft: return "5"
        case .bottomRight: return "6"
        case .firstThird: return "7"
        case .middleThird: return "8"
        case .lastThird: return "9"
        case .maximize: return "0"
        case .center: return "⇧0"
        }
    }
}

/// The real window remains in place until the user chooses a destination.
final class WindowLayoutPicker: NSPanel {
    var onFinish: ((WindowLayout?) -> Void)?
    private let selection = LayoutSelection()
    private var buttonFrames: [WindowLayout: CGRect] = [:]
    private var layoutArea = CGRect.null
    let hasSnapshot: Bool
    var previewedLayout: WindowLayout? { selection.layout }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(app: NSRunningApplication, display: WindowLayoutDisplay, original: CGRect, snapshot: CGImage?,
         shortcut: (WindowLayout) -> String? = { _ in nil }) {
        hasSnapshot = snapshot != nil
        super.init(contentRect: display.visible, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "窗口分屏"
        isReleasedWhenClosed = false
        animationBehavior = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        sharingType = .none
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        level = .popUpMenu
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        var shortcuts: [WindowLayout: String] = [:]
        for layout in WindowLayout.allCases { shortcuts[layout] = shortcut(layout) }
        let board = LayoutBoard(selection: selection, appName: app.localizedName ?? "当前应用", icon: app.icon,
                                display: display, original: original, snapshot: snapshot, shortcuts: shortcuts,
                                choose: { [weak self] in self?.onFinish?($0) })
            .onPreferenceChange(LayoutButtonFrames.self) { [weak self] frames in
                self?.buttonFrames = frames
                self?.layoutArea = frames.values.reduce(CGRect.null) { $0.union($1) }
            }
        contentView = NSHostingView(rootView: board)
        NotificationCenter.default.addObserver(self, selector: #selector(cancelPicker),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(cancelPicker),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func present() {
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = animate ? 0 : 1
        makeKeyAndOrderFront(nil)
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                animator().alphaValue = 1
            }
        }
    }

    func buttonFrame(for layout: WindowLayout) -> CGRect? {
        guard let frame = buttonFrames[layout] else { return nil }
        return contentView?.convert(frame, to: nil)
    }

    @objc private func cancelPicker() { onFinish?(nil) }
    override func resignKey() {
        super.resignKey()
        cancelPicker()
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey(event) { return }
        if event.type == .mouseMoved, let contentView {
            let point = contentView.convert(event.locationInWindow, from: nil)
            let layout = buttonFrames.first { $0.value.contains(point) }?.key
            // Keep the last preview while crossing the small gaps between diagrams.
            if layout != selection.layout, layout != nil || !layoutArea.contains(point) { selection.layout = layout }
        }
        super.sendEvent(event)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let chord = KeyChord(event: event)
        let code = Int(event.keyCode)
        if code == kVK_Escape { cancelPicker(); return true }
        guard chord.modifiers == 0 || chord.modifiers == KeyChord.shift else { return false }
        if let digit = KeyChord.digits[chord.key] {
            let key = (chord.modifiers == KeyChord.shift ? "⇧" : "") + String(digit)
            if !event.isARepeat, let layout = WindowLayout.allCases.first(where: { $0.pickerKey == key }) {
                onFinish?(layout)
            }
            return true
        }
        guard chord.modifiers == 0 else { return false }
        switch code {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat, let layout = selection.layout { onFinish?(layout) }
        case kVK_LeftArrow, kVK_RightArrow, kVK_DownArrow, kVK_UpArrow:
            movePreview(code)
        default: return false
        }
        return true
    }

    private func movePreview(_ code: Int) {
        guard let current = selection.layout, let source = buttonFrames[current] else {
            switch code {
            case kVK_RightArrow: selection.layout = .right
            case kVK_UpArrow: selection.layout = .topLeft
            case kVK_DownArrow: selection.layout = .firstThird
            default: selection.layout = .left
            }
            return
        }
        // Use the same top-left-origin hit areas as the pointer. Only cross a shared row or column.
        let horizontal = code == kVK_LeftArrow || code == kVK_RightArrow
        let direction: CGFloat = code == kVK_RightArrow || code == kVK_DownArrow ? 1 : -1
        var bestDistance = CGFloat.infinity
        var neighbor: WindowLayout?
        for layout in WindowLayout.allCases where layout != current {
            guard let rect = buttonFrames[layout] else { continue }
            let dx = rect.midX - source.midX, dy = rect.midY - source.midY
            let overlap = horizontal ? (source.height + rect.height) / 2 - abs(dy)
                                     : (source.width + rect.width) / 2 - abs(dx)
            guard overlap > 1, direction * (horizontal ? dx : dy) > 1 else { continue }
            let distance = hypot(dx, dy)
            // Prefer the top/left tile on a tie, allowing for pixel rounding.
            if distance < bestDistance - 1 { bestDistance = distance; neighbor = layout }
        }
        if let neighbor { selection.layout = neighbor }
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
}

private final class LayoutSelection: ObservableObject {
    @Published var layout: WindowLayout?
}

private struct LayoutButtonFrames: PreferenceKey {
    static let defaultValue: [WindowLayout: CGRect] = [:]
    static func reduce(value: inout [WindowLayout: CGRect], nextValue: () -> [WindowLayout: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct LayoutBoard: View {
    @ObservedObject var selection: LayoutSelection
    let appName: String
    let icon: NSImage?
    let display: WindowLayoutDisplay
    let original: CGRect
    let snapshot: CGImage?
    let shortcuts: [WindowLayout: String]
    let choose: (WindowLayout?) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let highlight = Color(InterfaceStyle.skyBlue)

    var body: some View {
        GeometryReader { proxy in
            let width = min(1480, proxy.size.width * 0.92)
            let controls = min(430, max(350, width * 0.34))
            let gap = min(56, width * 0.04)
            let ratio = display.visible.width / display.visible.height
            let stageWidth = min(width - controls - gap, (proxy.size.height - 150) * ratio)
            let stageHeight = stageWidth / ratio
            ZStack {
                ZStack {
                    if !reduceTransparency { FrostedMaterial(appearance: .darkAqua) }
                    Color(red: 0.045, green: 0.065, blue: 0.10).opacity(reduceTransparency ? 1 : 0.77)
                }.contentShape(Rectangle()).onTapGesture { choose(nil) }
                HStack(alignment: .center, spacing: gap) {
                    VStack(spacing: 16) {
                        previewHeader
                        desktop(size: CGSize(width: stageWidth, height: stageHeight))
                    }.frame(width: stageWidth)
                    controlsView(tileHeight: max(108, controls * 0.28))
                        .frame(width: controls)
                }
            }
            .foregroundColor(.white)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .coordinateSpace(name: "layoutBoard")
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private var previewHeader: some View {
        let target = selection.layout.map(display.frame(for:)) ?? original
        return HStack(spacing: 10) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 30, height: 30) }
            Text(appName).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            Text(selection.layout?.title ?? "当前窗口")
                .font(.system(size: 14, weight: .medium)).foregroundColor(highlight)
            Text("\(Int(target.width.rounded())) × \(Int(target.height.rounded()))")
                .font(.system(size: 13, design: .monospaced)).foregroundColor(.white.opacity(0.7))
        }.lineLimit(1)
    }

    private func desktop(size: CGSize) -> some View {
        let scale = size.width / display.visible.width
        let initial = min(size.width / original.width, size.height / original.height) * 0.84
        let target = selection.layout.map { layout -> CGRect in
            let frame = display.localFrame(for: layout)
            return CGRect(x: frame.minX * scale, y: (display.visible.height - frame.maxY) * scale,
                          width: frame.width * scale, height: frame.height * scale)
        }
            ?? CGRect(x: (size.width - original.width * initial) / 2, y: (size.height - original.height * initial) / 2,
                      width: original.width * initial, height: original.height * initial)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(InterfaceStyle.actionBlue), Color(red: 0.10, green: 0.21, blue: 0.42),
                                    Color(red: 0.35, green: 0.23, blue: 0.58)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [highlight.opacity(0.45), .clear], center: .bottomLeading,
                           startRadius: 0, endRadius: size.width * 0.75)
            Group {
                if let snapshot {
                    Image(decorative: snapshot, scale: 1).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color(white: 0.16)
                        VStack(spacing: 8) {
                            if let icon { Image(nsImage: icon).resizable().frame(width: 44, height: 44) }
                            Text("窗口示意").font(.system(size: 13, weight: .medium))
                        }
                    }
                }
            }
            .frame(width: target.width, height: target.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(selection.layout == nil ? .white.opacity(0.35) : highlight, lineWidth: 2))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .position(x: target.midX, y: target.midY)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selection.layout)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.2)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(appName) · \(selection.layout?.title ?? "当前窗口")")
    }

    private func controlsView(tileHeight: CGFloat) -> some View {
        VStack(spacing: 22) {
            HStack {
                Text("窗口分屏").font(.system(size: 20, weight: .semibold))
                Spacer()
                Text("悬停预览，点击确认").font(.system(size: 12)).foregroundColor(.white.opacity(0.7))
                Button { choose(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26).background(.white.opacity(0.10), in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("取消分屏")
            }
            VStack(spacing: 18) {
                HStack(spacing: 16) {
                    diagram("左右分屏", [.left, .right], height: tileHeight)
                    diagram("四角分屏", [.topLeft, .topRight, .bottomLeft, .bottomRight], height: tileHeight)
                }
                HStack(spacing: 16) {
                    diagram("三等分", [.firstThird, .middleThird, .lastThird], height: tileHeight)
                    VStack(alignment: .leading, spacing: 8) {
                        groupHeading("单窗口")
                        VStack(spacing: 6) {
                            targetButton(.maximize, symbol: "arrow.up.left.and.arrow.down.right")
                            targetButton(.center, symbol: "rectangle.center.inset.filled")
                        }.frame(height: tileHeight)
                    }.frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 4) {
                keyHint("←↑↓→", "预览")
                Spacer(minLength: 0)
                keyHint("↩", "确认")
                Spacer(minLength: 0)
                keyHint("数字", "直选")
                Spacer(minLength: 0)
                keyHint("Esc", "取消")
            }.font(.system(size: 12)).foregroundColor(.white.opacity(0.82)).lineLimit(1)
        }
        .padding(22)
        .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.16)))
    }

    private func keyHint(_ key: String, _ action: String) -> some View {
        HStack(spacing: 5) {
            Text(key).padding(.horizontal, 5).frame(height: 20)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.32)))
            Text(action)
        }
    }

    private func groupHeading(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.8))
    }

    private func diagram(_ title: String, _ layouts: [WindowLayout], height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            groupHeading(title)
            GeometryReader { proxy in
                let bounds = CGRect(origin: .zero, size: proxy.size)
                ZStack(alignment: .topLeading) {
                    ForEach(layouts) { layout in
                        let slot = layout.frame(in: bounds, gap: 0)
                        targetButton(layout)
                            .frame(width: slot.width, height: slot.height)
                            .position(x: slot.midX, y: slot.midY)
                    }
                }
            }
            .padding(3)
            .frame(height: height)
            .background(.black.opacity(0.17), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.22)))
        }
    }

    private func targetButton(_ layout: WindowLayout, symbol: String? = nil) -> some View {
        let active = selection.layout == layout
        let ink = active ? Color(white: 0.09) : .white
        let key = Text(layout.pickerKey)
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .frame(width: symbol == nil ? 25 : 35, height: 24)
            .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ink.opacity(0.32)))
        let hint = shortcuts[layout].map {
            Text($0).font(.system(size: 11, weight: .medium)).lineLimit(1)
                .minimumScaleFactor(0.7).foregroundColor(ink.opacity(0.82))
        }
        return Button { choose(layout) } label: {
            Group {
                if let symbol {
                    HStack(spacing: 7) {
                        key
                        Image(systemName: symbol).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(layout.title)
                            hint
                        }
                    }.frame(width: 112, alignment: .leading)
                } else {
                    VStack(spacing: 4) {
                        key
                        hint
                    }.padding(.horizontal, 2)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(active ? highlight : .white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
            .padding(symbol == nil ? 2 : 0).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(layout.title)，按 \(layout.pickerKey) 直接应用")
        .help([layout.title, layout.pickerKey, shortcuts[layout]].compactMap { $0 }.joined(separator: "  ·  "))
        .background(GeometryReader { geo in
            Color.clear.preference(key: LayoutButtonFrames.self, value: [layout: geo.frame(in: .named("layoutBoard"))])
        })
    }
}
