import SwiftUI
import AppKit

struct HoverNavigation: ViewModifier {
    var delay: UInt64 = 75
    var sidebarItem = false
    var allowed = true
    let select: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlActiveState) private var activeState
    @State private var enteredWindow: Int?

    private var activeWindow: Int? {
        guard allowed, enabled, activeState == .key, NSEvent.pressedMouseButtons == 0,
              let window = NSApp.keyWindow, window.isVisible, window.attachedSheet == nil,
              (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return nil }
        return window.windowNumber
    }

    func body(content: Content) -> some View {
        content
            .background {
                if sidebarItem && enteredWindow != nil {
                    RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.09))
                }
            }
            .onHover { enteredWindow = $0 ? activeWindow : nil }
            .onChange(of: activeState) { _ in enteredWindow = nil }
            .onChange(of: allowed && enabled) { if !$0 { enteredWindow = nil } }
            .onDisappear { enteredWindow = nil }
            .task(id: enteredWindow) {
                guard let window = enteredWindow else { return }
                try? await Task.sleep(nanoseconds: delay * 1_000_000)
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
                        .fill(selected ? Color(nsColor: .controlBackgroundColor) : .clear)
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: selected)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
