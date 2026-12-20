import XCTest
import IToolsCore

final class NetworkBaselineTests: XCTestCase {
    func testJoiningAndRemovingDockKeepsWiFiTraffic() throws {
        var network = NetworkBaseline()
        XCTAssertNil(network.update(["en0": (100, 200)], at: 0))
        let joined = try XCTUnwrap(network.update(["en0": (2_000_100, 600), "en7": (1_000_000_000, 40_000_000)], at: 2))
        XCTAssertEqual(joined.download, 1_000_000)
        XCTAssertEqual(joined.upload, 200)
        let both = try XCTUnwrap(network.update(["en0": (2_000_300, 700), "en7": (1_000_000_400, 40_000_300)], at: 4))
        XCTAssertEqual(both.download, 300)
        XCTAssertEqual(both.upload, 200)
        let removed = try XCTUnwrap(network.update(["en0": (2_000_500, 760)], at: 6))
        XCTAssertEqual(removed.download, 100)
        XCTAssertEqual(removed.upload, 30)
        let rejoined = try XCTUnwrap(network.update(["en0": (2_000_500, 760), "en7": (2_000_000_000, 80_000_000)], at: 8))
        XCTAssertEqual(rejoined.download, 0)
        XCTAssertEqual(rejoined.upload, 0)
    }

    func testRollbackRebasesOnlyAffectedInterface() throws {
        var network = NetworkBaseline()
        XCTAssertNil(network.update(["en0": (100, 200), "en1": (40, 80)], at: 0))
        let reset = try XCTUnwrap(network.update(["en0": (0, 9000), "en1": (60, 90)], at: 2))
        XCTAssertEqual(reset.download, 10)
        XCTAssertEqual(reset.upload, 5)
        let next = try XCTUnwrap(network.update(["en0": (60, 9020), "en1": (120, 0)], at: 4))
        XCTAssertEqual(next.download, 30)
        XCTAssertEqual(next.upload, 10)
        XCTAssertNil(network.update(["en0": (0, 0)], at: 6))
    }

    func testMissingSampleAndElapsedTimeRequireNewBaseline() throws {
        var network = NetworkBaseline()
        XCTAssertNil(network.update([:], at: 0))
        XCTAssertNil(network.update(["en0": (5, 10)], at: 1))
        XCTAssertNil(network.update([:], at: 2))
        XCTAssertNil(network.update(["en0": (10_000, 20_000)], at: 3))
        XCTAssertNil(network.update(["en0": (10_100, 20_100)], at: 3))
        let normal = try XCTUnwrap(network.update(["en0": (10_160, 20_130)], at: 4.5))
        XCTAssertEqual(normal.download, 40)
        XCTAssertEqual(normal.upload, 20)
    }
}
