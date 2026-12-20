import AppKit
import IToolsCore
import SwiftUI

enum HistoryPreviewSmokeChecks {
    static func run(destination: URL) throws {
        let model = AppModel()
        let capture = model.capture, original = capture.document
        let image = try RegionCaptureSmokeChecks.syntheticImage(width: 880, height: 512)
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        let folder = destination.appendingPathComponent("recent-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = try RegionCaptureSmokeChecks.syntheticImage(width: 240, height: 180)
        let old = NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:])!
        let names = (0..<12).map { String(format: "Shot-20261220-120000-%03d.png", $0) }
        for name in names + ["Long-20261220-120000-011.png"] {
            let file = folder.appendingPathComponent(name)
            try old.write(to: file)
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: file.path)
        }
        let url = folder.appendingPathComponent("Long-20261220-120000-012.png")
        try data.write(to: url)
        capture.recent = CaptureService.recentImages(in: folder)
        let fallback = CaptureService.recentImages(in: folder, created: { _ in nil })
        let byCreation = CaptureService.recentImages(in: folder, created: { $0 == url ? .distantPast : .distantFuture })
        guard capture.recent.first == url, fallback.first == url, fallback.count == 14, byCreation.last == url,
              fallback[1].lastPathComponent == names.last, fallback[2].lastPathComponent == "Long-20261220-120000-011.png" else {
            throw UserFacingError("Smoke: mixed long and regular screenshot chronology")
        }
        model.page = .capture

        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.identifier = AppDelegate.mainWindowID
        window.isReleasedWhenClosed = false
        window.center()
        defer {
            capture.pins.forEach { $0.close() }
            window.close()
        }
        func require(_ value: Bool, _ message: String) throws {
            if !value { throw UserFacingError("Smoke: history preview " + message) }
        }
        let tall = try RegionCaptureSmokeChecks.syntheticImage(width: 480, height: 2400)
        let png = NSBitmapImageRep(cgImage: tall).representation(using: .png, properties: [:])!
        let source = HistoryPreviewSource.clipboard(ClipEntry(kind: .image, text: "长图", source: "iTools",
            payload: [.init(type: NSPasteboard.PasteboardType.png.rawValue, data: png)]))
        try require(source.thumbnail(maxPixels: 464, fillsLongImage: true)?.width == 464 &&
                    source.thumbnail(maxPixels: 464, fillsLongImage: false)?.height == 464, "long image resolution")
        func markers(_ view: NSView) -> [HistoryPreviewTarget.Marker] {
            if let marker = view as? HistoryPreviewTarget.Marker { return [marker] }
            return view.subviews.flatMap(markers)
        }
        func mount<V: View>(_ view: V) throws -> HistoryPreviewTarget.Marker {
            let host = NSHostingView(rootView: view.frame(width: 980, height: 700))
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            host.layoutSubtreeIfNeeded()
            guard let marker = markers(host).first, !marker.visibleRect.isEmpty else {
                throw UserFacingError("Smoke: missing hover target")
            }
            return marker
        }
        func space(_ flags: NSEvent.ModifierFlags = [], repeating: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                            context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: repeating, keyCode: 49)!
        }
        func hover(_ marker: HistoryPreviewTarget.Marker) throws -> CGPoint {
            let rect = marker.convert(marker.visibleRect, to: nil)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            marker.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: point, modifierFlags: [], timestamp: 0,
                                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                                                           trackingNumber: 0, userData: nil)!)
            marker.show(at: point)
            guard let panel = marker.panel, panel.isVisible, panel.ignoresMouseEvents, window.isKeyWindow,
                  !panel.frame.intersects(window.convertToScreen(rect)) else { throw UserFacingError("Smoke: preview stole focus or covered its source") }
            return point
        }
        let recent = try mount(CapturePage(capture: capture, shortcuts: model.shortcuts))
        let count = NSPasteboard.general.changeCount
        let point = try hover(recent)
        try require(recent.handle(space(.command), mouseLocation: point) != nil, "intercepted modified Space")
        try require(recent.handle(space(repeating: true), mouseLocation: point) == nil && capture.pins.isEmpty, "pinned on repeat")
        try require(recent.handle(space(), mouseLocation: point) == nil && capture.pins.count == 1 && recent.panel == nil, "did not pin the recent screenshot")
        try require(capture.pins.first?.image.size.width == 880 && capture.document === original && capture.recent.first == url, "pinned thumbnail or modified editor")
        print("PASS: newest long image leads 12 regular shots and an older long image by creation date, stable filename fallback and hover Space pins the original")
        capture.pins.first?.close()
        try require(recent.handle(space(), mouseLocation: CGPoint(x: -1, y: -1)) != nil, "stale pointer")
        _ = try hover(recent)
        model.page = .clipboard
        let entry = ClipEntry(kind: .image, text: "测试图片", source: "iTools", payload: [.init(type: NSPasteboard.PasteboardType.png.rawValue, data: data)])
        model.clipboard.entries = [entry]
        let controller = ClipboardPanelController(model: model)
        let row = try mount(ClipboardPage(service: model.clipboard, shortcuts: model.shortcuts, showPanel: {}))
        try require(recent.panel == nil, "remained on page change")
        let rowPoint = try hover(row)
        try require(controller.handle(space(), mouseLocation: rowPoint) == nil && capture.pins.count == 1 && row.panel == nil, "did not pin the clipboard row")
        capture.pins.first?.close()
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        window.contentView?.addSubview(editor)
        window.makeFirstResponder(editor)
        try require(controller.handle(space(), mouseLocation: rowPoint) != nil && capture.pins.isEmpty, "intercepted text input")
        try require(NSPasteboard.general.changeCount == count, "changed the clipboard")
        print("PASS: recent screenshot and clipboard row preview/Space pin full image, leave editor and pasteboard unchanged, ignore repeats and text input")
    }
}
