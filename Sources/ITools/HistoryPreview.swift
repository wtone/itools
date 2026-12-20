import AppKit
import ImageIO
import IToolsCore
import SwiftUI

enum HistoryPreviewSource {
    case capture(URL)
    case clipboard(ClipEntry)

    var id: String {
        switch self {
        case .capture(let url): return url.absoluteString
        case .clipboard(let entry): return entry.id.uuidString
        }
    }

    var isImage: Bool {
        if case .clipboard(let entry) = self { return entry.kind == .image }
        return true
    }

    func thumbnail(maxPixels: Int, fillsLongImage: Bool) -> CGImage? {
        let source: CGImageSource?
        switch self {
        case .capture(let url): source = CGImageSourceCreateWithURL(url as CFURL, nil)
        case .clipboard(let entry):
            guard let data = entry.payload.first?.data else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let source else { return nil }
        var limit = maxPixels
        if fillsLongImage,
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
           let height = properties[kCGImagePropertyPixelHeight] as? Int, height > width * 3 {
            // The row fills its width with the top of a long screenshot. Bound decoding for very tall captures.
            limit = min(4096, maxPixels * height / width)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ] as CFDictionary)
    }
}

struct HistoryThumbnail: View {
    let source: HistoryPreviewSource
    let width: CGFloat
    let height: CGFloat
    var showWholeImage = false
    @State private var thumbnail: CGImage?

    var body: some View {
        Group {
            if let thumbnail {
                let image = Image(decorative: thumbnail, scale: 2).resizable()
                if !showWholeImage && thumbnail.height > thumbnail.width * 3 {
                    image.scaledToFill().frame(width: width, height: height, alignment: .top).clipped()
                        .overlay(alignment: .bottomTrailing) {
                            Text("长图").font(.system(size: 10, weight: .medium)).foregroundColor(.white)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(.black.opacity(0.62), in: Capsule()).padding(5)
                        }
                } else {
                    image.scaledToFit()
                }
            } else { Image(systemName: "photo").foregroundColor(.secondary) }
        }.frame(width: width, height: height)
            .task(id: source.id) {
                thumbnail = nil
                let pixels = Int(max(width, height) * 2)
                let image = await Task.detached(priority: .utility) { [source, showWholeImage] in
                    source.thumbnail(maxPixels: pixels, fillsLongImage: !showWholeImage)
                }.value
                if !Task.isCancelled { thumbnail = image }
            }
    }
}

extension View {
    func historyPreview(_ entry: ClipEntry) -> some View {
        background(HistoryPreviewTarget(source: .clipboard(entry)))
    }
}

private struct HistoryPreviewCard: View {
    let source: HistoryPreviewSource
    let size: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                switch source {
                case .capture(let url):
                    Label(url.lastPathComponent, systemImage: "photo")
                case .clipboard(let entry):
                    let app = ClipboardCardAssets.shared.source(entry.source)
                    if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                    Text(app.name)
                    Text(ClipboardCardAssets.timestamp(entry.date)).foregroundColor(InterfaceStyle.secondary)
                }
                Spacer(minLength: 2)
                if source.isImage {
                    HStack(spacing: 5) { ShortcutBadge(keys: "空格"); Text("贴图") }
                        .foregroundColor(accent).fixedSize()
                }
            }.font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            if source.isImage {
                HistoryThumbnail(source: source, width: size.width - 24, height: size.height - 56, showWholeImage: true)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if case .clipboard(let entry) = source {
                Text(verbatim: String(entry.previewText().prefix(3000))).font(.system(size: 14))
                    .lineSpacing(4).lineLimit(12).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12).frame(width: size.width, alignment: .topLeading)
        .frame(maxHeight: size.height, alignment: .topLeading)
        .foregroundColor(InterfaceStyle.text)
        .background(InterfaceStyle.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(InterfaceStyle.border.opacity(0.6)))
    }
}

struct HistoryPreviewTarget: NSViewRepresentable {
    let source: HistoryPreviewSource
    var pinRecent: ((CGRect) -> Void)?

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {
        if view.source?.id != source.id { view.dismiss() }
        view.source = source
        view.pinRecent = pinRecent
    }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.dismiss() }
    static func dismissCurrent() { Marker.current?.dismiss() }

    final class Marker: NSView {
        fileprivate var source: HistoryPreviewSource?
        fileprivate var pinRecent: ((CGRect) -> Void)?
        private var pending: Timer?
        private var monitor: Any?
        private(set) var panel: NSPanel?
        fileprivate static weak var current: Marker?

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow { dismiss() }
            super.viewWillMove(toWindow: newWindow)
        }
        override func mouseEntered(with event: NSEvent) {
            guard let window, window.isKeyWindow else { return }
            Self.current?.dismiss()
            Self.current = self
            pending = Timer.scheduledTimer(timeInterval: 0.16, target: self, selector: #selector(present), userInfo: nil, repeats: false)
            for name in [NSWindow.didResignKeyNotification, NSWindow.willBeginSheetNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(dismiss), name: name, object: window)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }
        override func mouseExited(with event: NSEvent) { dismiss() }

        private func hidePanel() {
            pending?.invalidate(); pending = nil
            if let panel { panel.parent?.removeChildWindow(panel); panel.close(); self.panel = nil }
        }

        @objc func dismiss() {
            hidePanel()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if Self.current === self { Self.current = nil }
            if let window { NotificationCenter.default.removeObserver(self, name: nil, object: window) }
        }

        private func visibleFrame(at point: CGPoint) -> CGRect? {
            guard let window, window.isKeyWindow, window.isVisible, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor, visibleRect.contains(convert(point, from: nil)) else { return nil }
            return window.convertToScreen(convert(visibleRect, to: nil))
        }

        func handle(_ event: NSEvent, mouseLocation: CGPoint? = nil) -> NSEvent? {
            guard event.type == .keyDown else { dismiss(); return event }
            guard let window, (event.window ?? NSApp.keyWindow) === window,
                  let frame = visibleFrame(at: mouseLocation ?? window.mouseLocationOutsideOfEventStream) else {
                dismiss(); return event
            }
            // The existing clipboard controller handles its rows and floating cards at key-down.
            guard let pinRecent, event.isPlainSpace, NSEvent.pressedMouseButtons == 0 else { return event }
            if let text = window.firstResponder as? NSTextView, text.isEditable || text.hasMarkedText() { return event }
            if !event.isARepeat { hidePanel(); pinRecent(frame) }
            return nil
        }

        @objc private func present() {
            guard let window else { dismiss(); return }
            show(at: window.mouseLocationOutsideOfEventStream)
        }

        func show(at point: CGPoint) {
            pending?.invalidate(); pending = nil
            guard let window, let source, let target = visibleFrame(at: point),
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(window.convertPoint(toScreen: point)) }),
                  HoverTraversal.canSwitch(firstResponder: window.firstResponder, pressedButtons: NSEvent.pressedMouseButtons)
            else { dismiss(); return }
            let visible = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let above = visible.maxY - target.maxY - 10, below = target.minY - visible.minY - 10
            let width = min(440, visible.width), maxHeight = min(306, max(above, below))
            guard maxHeight >= 110 else { dismiss(); return }
            let host = NSHostingView(rootView: HistoryPreviewCard(source: source, size: CGSize(width: width, height: maxHeight)))
            let height = source.isImage ? maxHeight : min(maxHeight, host.fittingSize.height)
            let x = max(visible.minX, min(target.midX - width/2, visible.maxX - width))
            let y = above >= height ? target.maxY + 10 : target.minY - 10 - height
            let frame = CGRect(x: x, y: y, width: width, height: height)
            let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
            panel.ignoresMouseEvents = true; panel.sharingType = .none; panel.isReleasedWhenClosed = false
            panel.appearance = window.effectiveAppearance
            panel.contentView = host
            window.addChildWindow(panel, ordered: .above)
            self.panel = panel
        }
    }
}
