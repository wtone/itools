import XCTest
@testable import IToolsCore

final class ClipboardBackupTests: XCTestCase {
    private func destination() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("剪贴板.json")
    }

    private func entry(_ index: Int) -> ClipEntry {
        let text = "客户 \(index)"
        var item = ClipEntry(kind: .text, text: text, source: "fixture",
                             payload: [.init(type: "public.utf8-plain-text", data: Data(text.utf8))],
                             date: Date(timeIntervalSince1970: 1_800_000_000 - Double(index)))
        item.pinned = true
        item.group = index.isMultiple(of: 2) ? "A" : "B"
        return item
    }

    func testSingleVolumeAndSplitBackupRestoreAllPinsInLegacyFormat() throws {
        let url = try destination(), entries = (0...5000).map(entry)
        let single = try ClipboardBackup(Array(entries.prefix(5000)), destination: url)
        XCTAssertEqual(single.files, [url])
        try single.write()
        XCTAssertEqual(try ClipboardBackup.read(url), Array(entries.prefix(5000)))
        let original = try Data(contentsOf: url)
        XCTAssertThrowsError(try single.write())
        XCTAssertEqual(try Data(contentsOf: url), original)

        let split = try ClipboardBackup(entries, destination: url)
        XCTAssertEqual(split.files.map(\.lastPathComponent), ["剪贴板-001-of-002.json", "剪贴板-002-of-002.json"])
        try split.write()
        var restored = [ClipEntry]()
        for file in split.files {
            let volume = try ClipboardBackup.read(file)
            XCTAssertEqual(try JSONDecoder().decode([ClipEntry].self, from: Data(contentsOf: file)), volume)
            let merged = HistoryPolicy().merging(volume, into: restored)
            XCTAssertEqual(merged.added, volume.count)
            restored = merged.entries
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        }
        XCTAssertEqual(restored, entries)
        let legacy = url.deletingLastPathComponent().appendingPathComponent("legacy.json")
        try JSONEncoder().encode(entries).write(to: legacy)
        XCTAssertThrowsError(try ClipboardBackup.read(legacy))
        try JSONEncoder().encode([entries[0]]).write(to: legacy)
        XCTAssertEqual(try ClipboardBackup.read(legacy), [entries[0]])
    }

    func testEncodedVolumeSizeAndSharedEntryLimits() throws {
        let url = try destination()
        let bytes = Data(repeating: 0, count: 10 * 1024 * 1024)
        var item = ClipEntry(kind: .image, text: "", source: "fixture", payload: [.init(type: "public.png", data: bytes)])
        // 120 MiB of payload expands to more than 150 MiB after Base64 encoding.
        let split = try ClipboardBackup(Array(repeating: item, count: 12), destination: url)
        XCTAssertEqual(split.files.count, 2)
        item.text = "x"
        XCTAssertThrowsError(try ClipboardBackup([item], destination: url))
        try JSONEncoder().encode([item]).write(to: url)
        XCTAssertThrowsError(try ClipboardBackup.read(url))
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: 150 * 1024 * 1024 + 1)
        try file.close()
        XCTAssertThrowsError(try ClipboardBackup.read(url)) { error in
            XCTAssertTrue(error.localizedDescription.contains("150 MiB"))
        }
    }

    func testConflictsAndCancellationNeverPublishAnIncompleteVolume() throws {
        let entries = Array(repeating: entry(0), count: 5001)
        let existing = try ClipboardBackup(entries, destination: destination())
        let sentinel = Data("existing".utf8)
        try sentinel.write(to: existing.files[1])
        XCTAssertThrowsError(try existing.write()) { error in
            XCTAssertTrue(error.localizedDescription.contains(existing.files[1].path))
        }
        XCTAssertFalse(AdvancedFiles.exists(existing.files[0]))
        XCTAssertEqual(try Data(contentsOf: existing.files[1]), sentinel)

        for cancel in [true, false] {
            let split = try ClipboardBackup(entries, destination: destination())
            let first = split.files[0], last = split.files[1]
            XCTAssertThrowsError(try split.write {
                guard AdvancedFiles.exists(first) else { return false }
                if !cancel && !AdvancedFiles.exists(last) { try? sentinel.write(to: last, options: .withoutOverwriting) }
                return cancel
            }) { error in
                XCTAssertTrue(error.localizedDescription.contains("1/2"))
                XCTAssertTrue(error.localizedDescription.contains(last.lastPathComponent))
            }
            XCTAssertEqual(try ClipboardBackup.read(first).count, 5000)
            if cancel { XCTAssertFalse(AdvancedFiles.exists(last)) }
            else { XCTAssertEqual(try Data(contentsOf: last), sentinel) }
        }
    }
}
