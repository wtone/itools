import XCTest
@testable import IToolsCore

final class ClipboardImportTests: XCTestCase {
    private func entry(_ value: String) -> ClipEntry {
        ClipEntry(kind: .text, text: value, source: "fixture", payload: [.init(type: "public.utf8-plain-text", data: Data(value.utf8))])
    }
    func testMergePreservesLocalOrganizationAndIsIdempotent() throws {
        var local = entry("号码 1")
        local.date = Date().addingTimeInterval(-30)
        local.pinned = true
        local.group = "工作"
        let incoming = [entry("号码 1"), entry("号码 2")]
        let policy = HistoryPolicy()
        let first = policy.merging(incoming, into: [local])
        XCTAssertEqual(first.skipped, 0)
        XCTAssertEqual(first.added, 1)
        XCTAssertEqual(first.updated, 1)
        XCTAssertEqual(first.removed, 0)
        XCTAssertEqual(first.notRetained, 0)
        XCTAssertEqual(first.entries.count, 2)
        let match = try XCTUnwrap(first.entries.first { $0.id == local.id })
        XCTAssertTrue(match.pinned)
        XCTAssertEqual(match.group, "工作")
        XCTAssertEqual(match.date, incoming[0].date)
        let again = policy.merging(incoming, into: first.entries)
        XCTAssertEqual(again.entries, first.entries)
        XCTAssertEqual(again.notRetained, 2)
        XCTAssertEqual(again.updated + again.added + again.skipped + again.removed, 0)
    }
    func testMergeRejectsContradictoryContentsAndConflictingIDs() throws {
        let local = entry("local")
        var mismatch = entry("VIP-0002")
        mismatch.text = "VIP-0001"
        var duplicate = entry("a")
        duplicate.payload.append(contentsOf: entry("b").payload)
        var conflict = entry("other")
        conflict.id = local.id
        var disguised = entry("spoof")
        disguised.kind = .image
        var file = ClipEntry(kind: .files, text: "real.txt", source: "test", payload: [
            .init(type: "com.itools.file-list", data: try JSONEncoder().encode(["file:///tmp/real.txt"]))
        ])
        let valid = file
        file.text = "fake.txt"
        let result = HistoryPolicy().merging([mismatch, duplicate, conflict, disguised, file, valid], into: [local])
        XCTAssertEqual(result.skipped, 5)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.notRetained + result.updated + result.removed, 0)
        XCTAssertEqual(Set(result.entries.map(\.id)), Set([local.id, valid.id]))
    }
    func testMergeKeepsValidFormattingAndAppliesRetention() {
        var rich = entry("hello")
        rich.payload.append(.init(type: "public.rtf", data: Data(#"{\rtf1 hello}"#.utf8)))
        rich.payload.append(.init(type: "public.html", data: Data("<b>hello</b>".utf8)))
        var expired = entry("expired")
        expired.date = Date().addingTimeInterval(-31 * 86400)
        let result = HistoryPolicy().merging([rich, expired], into: [])
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.entries, [rich])
        XCTAssertEqual(result.notRetained, 1)

        let onlyExpired = HistoryPolicy().merging([expired], into: [rich])
        XCTAssertEqual(onlyExpired.entries, [rich])
        XCTAssertEqual(onlyExpired.notRetained, 1)
        XCTAssertEqual(onlyExpired.added + onlyExpired.updated + onlyExpired.skipped + onlyExpired.removed, 0)
    }
    func testMergeAtCapacityCountsLocalEvictionsWithoutRemovingPins() {
        let now = Date()
        var local = (1...100).map { i in
            var item = entry("local \(i)")
            item.date = now.addingTimeInterval(-Double(i))
            return item
        }
        local[99].pinned = true
        let imported = (1...10).map { entry("new \($0)") }
        let result = HistoryPolicy(maxCount: 100).merging(imported, into: local, now: now)
        XCTAssertEqual(result.added, 10)
        XCTAssertEqual(result.removed, 10)
        XCTAssertEqual(result.updated + result.notRetained + result.skipped, 0)
        XCTAssertEqual(result.entries.count, 100)
        XCTAssertEqual(Array(result.entries.dropFirst(10)), Array(local.prefix(89)) + [local[99]])
    }
    func testMergeOnlyCountsUpdatesSurvivingByteBudget() {
        let now = Date()
        var local = entry("old")
        local.date = now.addingTimeInterval(-20)
        var updated = entry("old")
        updated.date = now.addingTimeInterval(-10)
        let latest = entry("new")
        let result = HistoryPolicy(maxBytes: latest.byteCount).merging([updated, latest, latest], into: [local], now: now)
        XCTAssertEqual(result.entries, [latest])
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(result.updated, 0)
        XCTAssertEqual(result.notRetained, 2)
        XCTAssertEqual(result.skipped, 0)
    }
}
