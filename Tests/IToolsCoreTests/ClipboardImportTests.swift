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
        XCTAssertEqual(first.entries.count, 2)
        let match = try XCTUnwrap(first.entries.first { $0.id == local.id })
        XCTAssertTrue(match.pinned)
        XCTAssertEqual(match.group, "工作")
        XCTAssertEqual(match.date, incoming[0].date)
        XCTAssertEqual(policy.merging(incoming, into: first.entries).entries, first.entries)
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
    }
}
