import SwiftUI
import AppKit

struct HoverTraversal {
    let window: Int
    let delay: UInt64
    let exited: TimeInterval

    func crossesNeighbor(window: Int, delay: UInt64, now: TimeInterval) -> Bool {
        self.window == window && self.delay == delay && delay >= 16 && now - exited <= 0.045
    }

    static func movingQuickly(from start: CGPoint, to end: CGPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) >= 6
    }

    static func canSwitch(firstResponder: NSResponder?, pressedButtons: Int) -> Bool {
        pressedButtons == 0 && (firstResponder as? NSTextView)?.hasMarkedText() != true
    }

    static var activeWindow: NSWindow? {
        guard let window = NSApp.keyWindow, window.isVisible, window.attachedSheet == nil,
              canSwitch(firstResponder: window.firstResponder, pressedButtons: NSEvent.pressedMouseButtons) else { return nil }
        return window
    }
}

struct HoverNavigation: ViewModifier {
    var delay: UInt64 = 75
    var allowed = true
    let select: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlActiveState) private var activeState
    @State private var enteredWindow: Int?
    @MainActor private static var lastExit: HoverTraversal?

    private var activeWindow: Int? {
        guard allowed, enabled, activeState == .key else { return nil }
        return HoverTraversal.activeWindow?.windowNumber
    }

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if !inside, let window = enteredWindow {
                    Self.lastExit = HoverTraversal(window: window, delay: delay, exited: ProcessInfo.processInfo.systemUptime)
                }
                enteredWindow = inside ? activeWindow : nil
            }
            .onChange(of: activeState) { _ in enteredWindow = nil }
            .onChange(of: allowed && enabled) { if !$0 { enteredWindow = nil } }
            .onDisappear { enteredWindow = nil }
            .task(id: enteredWindow) {
                guard let window = enteredWindow else { return }
                if Self.lastExit?.crossesNeighbor(window: window, delay: delay, now: ProcessInfo.processInfo.systemUptime) == true {
                    // Sample the last 16 ms of the regular dwell, then wait only while crossing at speed.
                    try? await Task.sleep(nanoseconds: (delay - 16) * 1_000_000)
                    for _ in 0..<16 {
                        guard !Task.isCancelled, enteredWindow == window, activeWindow == window else { return }
                        let start = NSEvent.mouseLocation
                        try? await Task.sleep(nanoseconds: 16_000_000)
                        if !HoverTraversal.movingQuickly(from: start, to: NSEvent.mouseLocation) { break }
                    }
                } else {
                    try? await Task.sleep(nanoseconds: delay * 1_000_000)
                }
                guard !Task.isCancelled, enteredWindow == window, activeWindow == window else { return }
                select()
            }
    }
}

struct HoverTabs: View {
    let first: String
    let second: String
    @Binding var selection: Bool
    var delay: UInt64 = 75
    var allowsHover: () -> Bool = { true }
    @State private var previewTab: Bool?

    static func clipboard(_ title: String, snippets: Binding<Bool>) -> HoverTabs {
        HoverTabs(first: title, second: "快捷短语", selection: snippets, allowsHover: { !snippets.wrappedValue })
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 1) {
            tab(first, value: false)
            tab(second, value: true)
        }
        .padding(2)
        .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
        .onMoveCommand { direction in
            if direction == .left { selection = false }
            if direction == .right { selection = true }
        }
    }

    private func tab(_ title: String, value: Bool) -> some View {
        let selected = selection == value
        let choose = { if selection != value { selection = value } }
        return Button(action: choose) {
            Text(title).font(.system(size: 12, weight: selected ? .medium : .regular))
                .lineLimit(1).frame(maxWidth: .infinity, minHeight: 21)
                .background {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(selected ? Color(nsColor: .controlBackgroundColor) : previewTab == value ? Color.primary.opacity(0.08) : .clear)
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: selected)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside && !selected && !allowsHover() { previewTab = value }
            else if previewTab == value { previewTab = nil }
        }
        .modifier(HoverNavigation(delay: delay, allowed: !selected) {
            if allowsHover() { choose() }
        })
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct HoverDisclosure<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(title, isExpanded: $expanded, content: content)
            .modifier(HoverNavigation(delay: 160, allowed: !expanded) { expanded = true })
    }
}
