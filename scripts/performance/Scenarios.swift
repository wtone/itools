import AppKit
import AVFoundation
import SwiftUI
import IToolsCore
@testable import ITools

@main @MainActor struct Scenarios {
    static func main() throws {
        let scenario = CommandLine.arguments[2]
        let enabled = CommandLine.arguments.last == "on"
        UserDefaults.standard.setVolatileDomain(["monitor.enabled": enabled, "clipboard.enabled": false],
                                                forName: UserDefaults.argumentDomain)
        if scenario == "panel" { NSApplication.shared.setActivationPolicy(.prohibited) }
        let model = scenario == "panel" ? AppModel() : nil
        let monitor = model?.monitor ?? MonitorService()
        precondition(monitor.enabled == enabled)
        var updates = 0
        let observer = monitor.$snapshot.dropFirst().sink { _ in updates += 1 }
        monitor.start()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        Metrics.header()
        let start = Metrics()
        try autoreleasepool {
            switch scenario {
            case "panel": panel(model!)
            case "stitch": stitch()
            case "record": try record()
            default: preconditionFailure()
            }
        }
        let closed = Metrics(), count = updates
        closed.report(scenario, since: start, samples: count)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 300))
        Metrics().report("after-close", since: closed, samples: updates - count)
        monitor.stop()
        observer.cancel()
        precondition(enabled ? updates > count : updates == 0)
    }

    static func panel(_ model: AppModel) {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let placement = MenuPanelPlacement.resolve(pointer: CGPoint(x: 720, y: 880),
            screens: [MenuPanelScreen(id: 1, frame: screen, visibleFrame: screen)])!
        let window = StatusQuickPanel()
        defer { window.close() }
        for attempt in 0...20 {
            autoreleasepool {
                let start = Metrics()
                model.quickSystem.refresh()
                let panel = QuickPanelView(model: model, monitor: model.monitor, preferences: model.quickPanel,
                    system: model.quickSystem, awake: model.awake, recorder: model.recorder,
                    clipboard: model.clipboard, shortcuts: model.shortcuts, run: { _ in }, openSystem: { _ in },
                    navigate: { _ in }, close: {}, quit: {}, stopRecording: {}, includesBackground: false)
                let view = NSHostingView(rootView: StatusPanelChrome(placement: placement, content: panel))
                window.contentView = view
                window.setFrame(placement.frame, display: false)
                view.frame = NSRect(origin: .zero, size: placement.frame.size)
                view.layoutSubtreeIfNeeded()
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let end = Metrics()
                precondition(!window.isVisible && bitmap.pixelsWide >= 540 && bitmap.pixelsHigh >= 570)
                end.report(attempt == 0 ? "cold" : "warm-\(attempt)", since: start)
                window.contentView = nil
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    static func stitch() {
        let width = 640, height = 384, step = 120, count = 30
        let row = width * 4
        var page = [UInt8](repeating: 255, count: (height + (count - 1) * step) * row)
        var seed: UInt32 = 12345
        for p in stride(from: 0, to: page.count, by: 4) {
            seed = seed &* 1664525 &+ 1013904223
            page[p] = UInt8(seed >> 24)
            page[p + 1] = UInt8(truncatingIfNeeded: seed >> 16)
            page[p + 2] = UInt8(truncatingIfNeeded: seed >> 8)
        }
        let stitcher = ScrollingStitcher()
        for frame in 0..<count {
            let offset = frame * step * row
            let pixels = Array(page[offset..<(offset + height * row)])
            let result = stitcher.append(ScrollFrame(width: width, height: height, rgba: pixels))
            precondition(result == .added(frame == 0 ? height : step))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
        }
        precondition(stitcher.output?.rgba == page)
    }

    static func record() throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ITOOLS_SMOKE_OUTPUT"]!)
        let temp = directory.appendingPathComponent("synthetic.mov")
        let saved = directory.appendingPathComponent("saved.mov")
        let writer = try AVAssetWriter(outputURL: temp, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1280, AVVideoHeightKey: 720
        ])
        input.expectsMediaDataInRealTime = true
        let source = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1280, kCVPixelBufferHeightKey as String: 720
        ])
        writer.add(input)
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let start = Date()
        for frame in 0..<300 {
            RunLoop.main.run(until: start.addingTimeInterval(Double(frame) / 30))
            while !input.isReadyForMoreMediaData {
                precondition(writer.status == .writing && Date().timeIntervalSince(start) < 60)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
            }
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                guard let pool = source.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                    throw UserFacingError("Cannot allocate synthetic frame")
                }
                precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
                let base = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
                memset(base, 32, 720 * stride)
                memset(base.advanced(by: (frame * 4 % 640) * stride), 220, 80 * stride)
                CVPixelBufferUnlockBaseAddress(buffer, [])
                precondition(source.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 10, timescale: 1))
        writer.finishWriting {}
        while writer.status == .writing {
            precondition(Date().timeIntervalSince(start) < 60)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        guard writer.status == .completed,
              case .saved(let url) = RecordingService.finish(temp, destination: saved, error: nil),
              url == saved, abs(AVURLAsset(url: saved).duration.seconds - 10) < 0.01 else {
            throw UserFacingError("Synthetic MOV was not saved correctly")
        }
    }
}
