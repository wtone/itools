import Foundation
import XCTest
@testable import IToolsCore

final class GitHubUpdateClientTests: XCTestCase {
    private func client(_ fixture: String = "valid", _ architecture: MacArchitecture = .arm64) -> GitHubUpdateClient {
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["X-Test-Release": fixture]
        config.protocolClasses = [ReleaseFixture.self]
        return GitHubUpdateClient(session: URLSession(configuration: config), architecture: architecture)
    }

    func testSelectsArchitectureAndComparesVersionsNumerically() async throws {
        for chip in [MacArchitecture.arm64, .x86_64] {
            let service = client("valid", chip)
            let result = try await service.check(currentVersion: "0.9.99")
            guard case .available(let update) = result else { return XCTFail("Expected a new release") }
            XCTAssertEqual(update.fileName, "iTools-0.10.1-\(chip.rawValue).dmg")
            XCTAssertEqual(update.notes, "更新说明")
            XCTAssertEqual(update.releaseURL.absoluteString, "https://github.com/wtone/itools/releases/tag/v0.10.1")
            for current in ["0.10.1", "1.0.0"] {
                let status = try await service.check(currentVersion: current)
                XCTAssertEqual(status, .upToDate)
            }
        }
        for version in ["0.1", "1.0.0-rc", "0.01.0", "1.2.3/../4", "-1.0.0"] {
            XCTAssertNil(AppUpdate(version: version, notes: ""))
        }
    }

    func testDistinguishesUnpublishedReleasesFromFailures() async throws {
        for fixture in ["none", "draft", "prerelease"] {
            let result = try await client(fixture).check(currentVersion: "0.1.0")
            XCTAssertEqual(result, .noRelease)
        }
        for (fixture, expected) in [("limited", UpdateError.http(403)), ("invalid", .invalidRelease),
                                   ("foreign", .badSource), ("missing", .missingAsset)] {
            do {
                _ = try await client(fixture).check(currentVersion: "0.1.0")
                XCTFail("Accepted \(fixture)")
            } catch let error as UpdateError { XCTAssertEqual(error, expected) }
        }
    }

    func testDownloadsVerifiedAssetWithoutReplacingExistingFile() async throws {
        let folder = try temporaryFolder()
        let service = client()
        guard case .available(let update) = try await service.check(currentVersion: "0.1.0") else {
            return XCTFail("Expected download")
        }
        let existing = folder.appendingPathComponent(update.fileName)
        try Data("existing".utf8).write(to: existing)
        let file = try await service.download(update, into: folder)
        XCTAssertEqual(file.lastPathComponent, "iTools-0.10.1-arm64 2.dmg")
        XCTAssertEqual(try Data(contentsOf: existing), Data("existing".utf8))
        XCTAssertEqual(try Data(contentsOf: file), Data("abc".utf8))
        XCTAssertNotNil(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
    }

    func testRejectsWrongHashDuplicateChecksumAndForeignDownload() async throws {
        let folder = try temporaryFolder()
        let update = try XCTUnwrap(AppUpdate(version: "0.10.1", notes: "", architecture: .arm64))
        for (fixture, expected) in [("wrongHash", UpdateError.checksumMismatch), ("duplicate", .invalidChecksum),
                                   ("wrongFile", .invalidChecksum), ("foreignCDN", .badSource)] {
            do {
                _ = try await client(fixture).download(update, into: folder)
                XCTFail("Accepted \(fixture)")
            } catch let error as UpdateError { XCTAssertEqual(error, expected) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        }
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }
}

private final class ReleaseFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let fixture = request.value(forHTTPHeaderField: "X-Test-Release")
        let base = "https://github.com/wtone/itools/releases/download/v0.10.1/"
        let arm = "iTools-0.10.1-arm64.dmg", intel = "iTools-0.10.1-x86_64.dmg"
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        var url = request.url!
        let body: Data
        var status = 200
        switch url.absoluteString {
        case "https://api.github.com/repos/wtone/itools/releases/latest":
            if fixture == "none" { status = 404 }
            if fixture == "limited" { status = 403 }
            let names = fixture == "missing" ? [intel, "SHA256SUMS.txt"] : [arm, intel, "SHA256SUMS.txt"]
            let prefix = fixture == "foreign" ? "https://example.org/" : base
            let json: [String: Any] = [
                "tag_name": fixture == "invalid" ? "vbad" : "v0.10.1", "body": "更新说明",
                "draft": fixture == "draft", "prerelease": fixture == "prerelease",
                "assets": names.map { ["name": $0, "browser_download_url": prefix + $0] }
            ]
            body = try! JSONSerialization.data(withJSONObject: json)
        case base + "SHA256SUMS.txt":
            var manifest = "\(digest)  \(intel)\n"
            if fixture != "wrongFile" { manifest += "\(digest)  \(arm)\n" }
            if fixture == "duplicate" { manifest += manifest }
            body = Data(manifest.utf8)
        case base + arm:
            let host = fixture == "foreignCDN" ? "example.org" : "release-assets.githubusercontent.com"
            url = URL(string: "https://\(host)/asset")!
            body = Data((fixture == "wrongHash" ? "corrupted" : "abc").utf8)
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
