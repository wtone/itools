import AppKit
import AVFoundation
import IToolsCore

enum RecordingRecoverySmokeChecks {
    private static func writeFixture(_ file: URL) throws {
        let audio = try AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
        ])
        guard let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 44100),
              let channel = buffer.floatChannelData?[0] else { throw UserFacingError("Smoke: cannot generate recovery fixture") }
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { channel[i] = sin(Float(i) * 0.02) * 0.01 }
        try audio.write(from: buffer)
    }

    private static func wait(until ready: () -> Bool) throws {
        let timeout = Date().addingTimeInterval(5)
        while !ready() {
            guard Date() < timeout else { throw UserFacingError("Smoke: timed out waiting for recording recovery") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    static func run(destination: URL) throws {
        let manager = FileManager.default, id = UUID().uuidString
        let root = destination.appendingPathComponent("recovery-" + id), store = "recovery-" + id + ".json"
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        let presenter = NoticeCenter.shared.errorPresenter
        var notices = 0
        NoticeCenter.shared.errorPresenter = { _ in notices += 1 }
        defer {
            NoticeCenter.shared.errorPresenter = presenter
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: Storage.url(store))
        }
        let original = root.appendingPathComponent(".itools-recording-first.m4a")
        let swapped = root.appendingPathComponent(".itools-recording-swapped.m4a")
        let partial = root.appendingPathComponent(".itools-recording-partial.mov")
        let second = root.appendingPathComponent(".itools-recording-second.m4a")
        let saved = root.appendingPathComponent("lecture.m4a")
        try writeFixture(original)
        let bytes = try Data(contentsOf: original)
        try bytes.write(to: second)
        try bytes.write(to: swapped)
        try Data("partial".utf8).write(to: partial)
        let first = RecordingService(recoveryStore: store)
        let missing = try RecordingDestination(root.appendingPathComponent("missing/file.m4a"))
        let failed = RecordingService.finish(original, destination: missing, error: nil)
        guard case .retained(_, .moveFailed, true, _) = failed else { throw UserFacingError("Smoke: expected a recoverable move failure") }
        first.presentCompletion(failed, movie: false)
        first.presentCompletion(RecordingService.finish(swapped, destination: missing, error: nil), movie: false)
        first.presentCompletion(RecordingService.finish(partial, destination: nil, error: nil), movie: true)
        first.presentCompletion(RecordingService.finish(second, destination: try RecordingDestination(saved), error: nil), movie: false)
        try wait { notices >= 3 }
        guard first.latest == saved, first.recoveries.count == 3 else {
            throw UserFacingError("Smoke: a subsequent recording displaced earlier recovery files")
        }

        // A playable file at the same path with identical bytes is still a different original.
        try bytes.write(to: swapped, options: .atomic)
        let reopened = RecordingService(recoveryStore: store)
        try wait { reopened.recoveries.contains { $0.file == original && $0.playable } }
        guard let good = reopened.recoveries.first(where: { $0.file == original }),
              let bad = reopened.recoveries.first(where: { $0.file == partial }), !bad.playable,
              let replaced = reopened.recoveries.first(where: { $0.file == swapped }), !replaced.isOriginal, !replaced.playable,
              (try? replaced.copy(to: second)) == nil, (try? bad.copy(to: second)) == nil, !manager.fileExists(atPath: second.path) else {
            throw UserFacingError("Smoke: replaced or unreadable recovery offered more than file location")
        }
        reopened.saveRecoveryCopy(good, to: saved)
        try wait { !reopened.converting && notices >= 4 }
        guard reopened.recoveries.count == 3 else { throw UserFacingError("Smoke: failed Save As cleared recovery") }
        let copy = root.appendingPathComponent("recovered.m4a")
        reopened.saveRecoveryCopy(good, to: copy)
        try wait { !reopened.converting }
        guard reopened.latest == copy, try Data(contentsOf: copy) == bytes, try Data(contentsOf: original) == bytes,
              reopened.recoveries.count == 2, !reopened.recoveries.contains(good) else {
            throw UserFacingError("Smoke: Save As lost the original or cleared unrelated recovery files")
        }
        reopened.dismissRecovery(bad)
        let restored = RecordingService(recoveryStore: store)
        guard restored.recoveries == [replaced], try Data(contentsOf: partial) == Data("partial".utf8) else {
            throw UserFacingError("Smoke: dismissing a recording reminder removed the file or lost another reminder")
        }
        print("PASS: recording recovery survives later saves and restart, rejects replaced and invalid files, and clears only copied or dismissed reminders")
    }
}
