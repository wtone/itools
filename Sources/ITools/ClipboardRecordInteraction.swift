import SwiftUI
import AppKit
import IToolsCore

enum ClipboardRecordInteraction {
    static let hint = "单击复制 · 双击粘贴到之前的应用"
}

struct ClipboardHoverLift: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.offset(y: hovering && !reduceMotion ? -2 : 0)
            .shadow(color: .black.opacity(hovering ? 0.08 : 0), radius: 3, y: 2)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
}

extension View {
    @ViewBuilder func clipboardImageTarget(_ entry: ClipEntry, pinSelected: (() -> Void)? = nil) -> some View {
        if entry.kind == .image {
            let image = background(ClipboardImageTarget(id: entry.id))
            if let pinSelected {
                image.accessibilityAddTraits(.isSelected)
                    .accessibilityAction(named: Text("贴出选中图片"), pinSelected)
                    .help("⌘T 贴出选中图片 · 空格贴出鼠标下的图片")
            } else {
                image.help("悬停时按空格贴图 · " + ClipboardRecordInteraction.hint)
            }
        } else { self }
    }

    /// Resolve a double click before committing a single click. In particular, a short
    /// phrase containing {{clipboard}} must not be expanded once for each half of a double click.
    @ViewBuilder func clipboardRecordActions(showHint: Bool = true, copy: @escaping () -> Void, paste: @escaping () -> Void) -> some View {
        let row = contentShape(Rectangle())
            .gesture(TapGesture(count: 2).exclusively(before: TapGesture(count: 1)).onEnded { result in
                switch result {
                case .first: paste()
                case .second: copy()
                }
            })
            .accessibilityAction(named: Text("复制记录"), copy)
            .accessibilityAction(named: Text("粘贴记录"), paste)
        if showHint { row.help(ClipboardRecordInteraction.hint) }
        else { row }
    }
}

struct ClipboardImageTarget: NSViewRepresentable {
    let id: UUID
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.id = id }

    final class Marker: NSView {
        var id: UUID?
        var visibleArea: CGRect { bounds.intersection(visibleRect) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    // Resolve at key-down so scrolling or filtering under a stationary pointer cannot leave a stale hover.
    static func image(in view: NSView, at point: CGPoint) -> (id: UUID, frame: CGRect)? {
        image(in: view, matching: { $0.visibleArea.contains($0.convert(point, from: nil)) })
    }

    static func image(in view: NSView, matching matches: (Marker) -> Bool) -> (id: UUID, frame: CGRect)? {
        if let marker = view as? Marker, let id = marker.id, let window = marker.window,
           !marker.isHiddenOrHasHiddenAncestor, !marker.visibleArea.isEmpty, matches(marker) {
            return (id, window.convertToScreen(marker.convert(marker.visibleArea, to: nil)))
        }
        for child in view.subviews {
            if let match = image(in: child, matching: matches) { return match }
        }
        return nil
    }
}
