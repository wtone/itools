import XCTest
@testable import IToolsCore

final class RecordingDestinationTests: XCTestCase {
    private var root: URL!
    private var file: URL { root.appendingPathComponent(".itools-recording.mov") }
    private var target: URL { root.appendingPathComponent("课件.mov") }
    private let recording = Data("new recording".utf8)
    private let original = Data("old".utf8)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try recording.write(to: file)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testNewNameAndConfirmedUnchangedReplacement() throws {
        for replacing in [false, true] {
            if replacing { try original.write(to: target) }
            let choice = try RecordingDestination(target)
            XCTAssertEqual(try choice.save(file), .saved)
            XCTAssertEqual(try Data(contentsOf: target), recording)
            XCTAssertFalse(AdvancedFiles.exists(file))
            try FileManager.default.moveItem(at: target, to: file)
        }
    }

    func testNewOccupantCannotBeOverwritten() throws {
        let choice = try RecordingDestination(target)
        try original.write(to: target)
        XCTAssertEqual(try choice.save(file), .changed)
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try Data(contentsOf: file), recording)
    }

    func testReplacedOrRemovedOriginalNeedsANewChoice() throws {
        try original.write(to: target)
        let choice = try RecordingDestination(target)
        let date = try target.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
        try original.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
        XCTAssertEqual(try choice.save(file), .changed)
        XCTAssertEqual(try Data(contentsOf: target), original)
        try FileManager.default.removeItem(at: target)
        XCTAssertEqual(try choice.save(file), .changed)
        XCTAssertFalse(AdvancedFiles.exists(target))
        XCTAssertEqual(try Data(contentsOf: file), recording)
    }

    func testDirectoryAndSymlinkAreNotReplacementConsent() throws {
        XCTAssertThrowsError(try RecordingDestination(root))
        let choice = try RecordingDestination(target)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: file)
        XCTAssertThrowsError(try RecordingDestination(target))
        XCTAssertEqual(try choice.save(file), .changed)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: target.path), file.path)
        XCTAssertEqual(try Data(contentsOf: file), recording)
    }

    func testSameLengthEditIsNotMistakenForOriginal() throws {
        try original.write(to: target)
        let choice = try RecordingDestination(target)
        let modified = Data("new".utf8)
        let writer = try FileHandle(forWritingTo: target)
        try writer.write(contentsOf: modified)
        try writer.close()
        XCTAssertEqual(try choice.save(file), .changed)
        XCTAssertEqual(try Data(contentsOf: target), modified)
        XCTAssertEqual(try Data(contentsOf: file), recording)
    }
}
