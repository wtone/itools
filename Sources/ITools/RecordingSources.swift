import AppKit
import ScreenCaptureKit
import IToolsCore

enum RecordingMode: String, CaseIterable {
    case display = "屏幕", region = "自定义区域", window = "应用窗口", audio = "仅录音"

    var symbol: String {
        switch self {
        case .display: return "display"
        case .region: return "viewfinder"
        case .window: return "macwindow"
        case .audio: return "waveform"
        }
    }
}

struct RecordingWindowSource: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let app: String
    let name: String
    let frame: CGRect
    var title: String { name.isEmpty || name == app ? app : app + " · " + name }

    @MainActor static func available() async throws -> [Self] {
        guard #available(macOS 12.3, *) else { throw UserFacingError("应用窗口录制需要 macOS 12.3 或更高版本。") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let top = NSScreen.screens.first?.frame.maxY else { return [] }
        return content.windows.compactMap { window in
            guard window.windowLayer == 0, window.frame.width >= 60, window.frame.height >= 44,
                  let owner = window.owningApplication, owner.processID != ProcessInfo.processInfo.processIdentifier,
                  !owner.applicationName.isEmpty else { return nil }
            let frame = CGRect(x: window.frame.minX, y: top - window.frame.maxY,
                               width: window.frame.width, height: window.frame.height)
            return Self(id: window.windowID, pid: owner.processID, app: owner.applicationName,
                        name: window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", frame: frame)
        }
    }
}

struct RecordingTarget: Identifiable {
    let displayID: CGDirectDisplayID
    let name: String
    let detail: String
    let window: RecordingWindowSource?
    var id: String { window.map { "window.\($0.pid).\($0.id)" } ?? "screen.\(displayID)" }

    static func displays() -> [Self] {
        NSScreen.screens.enumerated().compactMap { index, screen in
            guard let display = screen.captureGeometry else { return nil }
            let size = display.frame.size
            let resolution = "\(Int(size.width * display.scale)) × \(Int(size.height * display.scale))"
            let number = display.id == CGMainDisplayID() ? "主屏幕" : "屏幕 \(index + 1)"
            return Self(displayID: display.id, name: screen.localizedName, detail: "\(number) · \(resolution)", window: nil)
        }
    }

    static func application(_ window: RecordingWindowSource) -> Self? {
        let displays = NSScreen.screens.compactMap(\.captureGeometry)
        func overlap(_ display: CaptureDisplayGeometry) -> CGFloat {
            let rect = display.frame.intersection(window.frame)
            return rect.isNull ? 0 : rect.width * rect.height
        }
        guard let display = displays.max(by: { overlap($0) < overlap($1) }), overlap(display) > 0 else { return nil }
        return Self(displayID: display.id, name: window.app,
                    detail: window.name.isEmpty ? "窗口 \(window.id)" : window.name, window: window)
    }

    // Only generate small, in-memory thumbnails for the currently visible choices.
    func thumbnail(below host: CGWindowID) async -> CGImage? {
        guard !Task.isCancelled, !ProcessInfo.processInfo.arguments.contains("--smoke-test"),
              CGPreflightScreenCaptureAccess() else { return nil }
        let image: CGImage?
        if let window {
            image = CGWindowListCreateImage(.null, .optionIncludingWindow, window.id, [.boundsIgnoreFraming, .nominalResolution])
        } else {
            let bounds = CGDisplayBounds(displayID)
            guard !bounds.isEmpty else { return nil }
            image = CGWindowListCreateImage(bounds, .optionOnScreenBelowWindow, host, [.nominalResolution])
        }
        guard let image, !Task.isCancelled else { return nil }
        let scale = min(1, 640 / CGFloat(image.width), 360 / CGFloat(image.height))
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }
}
