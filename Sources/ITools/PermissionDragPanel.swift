import AppKit
import SwiftUI

final class PermissionDragPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private var observing = false

    init(center: PermissionCenter, english: Bool = Locale.preferredLanguages.first?.hasPrefix("en") == true) {
        let guide = PermissionDragGuide(kind: center.kind, english: english,
            reveal: { [weak center] in center?.revealApplication() },
            check: { [weak center] in center?.checkAfterDrag() },
            cancel: { [weak center] in center?.close() })
        let host = NSHostingView(rootView: guide)
        super.init(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        backgroundColor = .clear; isOpaque = false; hasShadow = true
        level = .floating; hidesOnDeactivate = false; isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        contentView = host
    }

    func followSettings() {
        observing = true
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(frontAppChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        frontAppChanged(nil)
    }

    func dismiss() {
        observing = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        orderOut(nil)
    }

    @objc private func frontAppChanged(_ notification: Notification?) {
        // frontmostApplication can still be iTools inside the activation notification.
        if let app = notification?.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier != SystemShortcut.settings.bundleID {
            orderOut(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.observing, !self.isVisible, let primary = NSScreen.screens.first,
                  let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == SystemShortcut.settings.bundleID else { return }
            let bounds = ScrollingCaptureController.visibleTargetWindows().filter { $0.pid == app.processIdentifier }
                .map(\.bounds).max { $0.width * $0.height < $1.width * $1.height }
            let settings = bounds.map { NSRect(x: $0.minX, y: primary.frame.maxY - $0.maxY, width: $0.width, height: $0.height) }
            let point = settings.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? primary
            self.setFrameOrigin(Self.origin(size: self.frame.size, settings: settings, visible: screen.visibleFrame))
            self.orderFrontRegardless()
        }
    }

    static func origin(size: NSSize, settings: NSRect?, visible: NSRect) -> NSPoint {
        let area = visible.insetBy(dx: 12, dy: 12)
        let right = area.maxX - size.width
        let x = min(right, max(area.minX, (settings ?? area).midX - size.width / 2))
        guard let settings else { return NSPoint(x: x, y: area.minY) }
        let below = settings.minY - size.height - 10
        if below >= area.minY { return NSPoint(x: x, y: below) }
        let y = min(area.maxY - size.height, max(area.minY, settings.minY))
        if settings.maxX + 10 <= right { return NSPoint(x: settings.maxX + 10, y: y) }
        if settings.minX - 10 - size.width >= area.minX { return NSPoint(x: settings.minX - 10 - size.width, y: y) }
        return NSPoint(x: x, y: area.minY)
    }
}

private struct PermissionDragGuide: View {
    let kind: PermissionKind
    let english: Bool
    let reveal: () -> Void
    let check: () -> Void
    let cancel: () -> Void

    private var title: String {
        if #available(macOS 14, *), kind == .screen {
            return english ? "Drag iTools to the top recording list" : "将图标拖入上方「录屏与系统录音」列表"
        }
        return english ? "Drag iTools to \(kind.englishTitle)" : "将图标拖入「\(kind.systemTitle)」列表"
    }

    var body: some View {
        HStack(spacing: 15) {
            AppBrandIcon(size: 52).frame(width: 72, height: 72)
                .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .overlay(AppDragIcon())
                .help(Bundle.main.bundlePath)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(english ? "Already listed? Turn on iTools. Can’t drag? Use +." : "已有 iTools 就打开开关，无法拖入时点「＋」。")
                    .font(.system(size: 12)).foregroundColor(.secondary)
                HStack(spacing: 16) {
                    Button(action: reveal) {
                        Label(english ? "Show in Finder" : "在访达中显示", systemImage: "folder")
                    }.buttonStyle(.link)
                    Button(english ? "Check access" : "返回检测", action: check)
                        .buttonStyle(.borderedProminent)
                }.controlSize(.small).padding(.top, 4)
            }
        }
        .padding(16).padding(.trailing, 18)
        .overlay(alignment: .topTrailing) {
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundColor(.secondary)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(4).accessibilityLabel(english ? "Close" : "关闭")
        }
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.12)))
        .fixedSize()
    }
}

private struct AppDragIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> PermissionAppIcon {
        let icon = PermissionAppIcon()
        icon.setAccessibilityElement(true)
        icon.setAccessibilityRole(.image)
        icon.setAccessibilityLabel("iTools.app")
        return icon
    }
    func updateNSView(_ nsView: PermissionAppIcon, context: Context) {}
}

final class PermissionAppIcon: NSView, NSDraggingSource {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        beginDraggingSession(with: [dragItem()], event: event, source: self)
    }
    func dragItem() -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage)
        return item
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
