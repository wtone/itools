import CoreServices
import Darwin
import Foundation

public enum MacArchitecture: String, Sendable {
    case arm64, x86_64

    public static var current: Self {
        #if arch(arm64)
        return .arm64
        #else
        var translated: Int32 = 0
        var size = MemoryLayout.size(ofValue: translated)
        let status = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
        return status == 0 && translated == 1 ? .arm64 : .x86_64
        #endif
    }
}

public enum UpdateCheck: Equatable, Sendable {
    case noRelease, upToDate, available(AppUpdate)
}

public struct AppUpdate: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let architecture: MacArchitecture
    public var fileName: String { "iTools-\(version)-\(architecture.rawValue).dmg" }
    public var releaseURL: URL { GitHubUpdateClient.releasesURL.appendingPathComponent("tag/v\(version)") }
    fileprivate var diskImage: URL { downloadURL(fileName) }
    fileprivate var checksums: URL { downloadURL("SHA256SUMS.txt") }
    fileprivate let components: [Int]

    public init?(version: String, notes: String, architecture: MacArchitecture = .current) {
        guard let components = Self.parse(version) else { return nil }
        self.version = version
        self.notes = notes
        self.architecture = architecture
        self.components = components
    }

    fileprivate static func parse(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.allSatisfy({ $0 >= 0 }), numbers.map(String.init).joined(separator: ".") == version else { return nil }
        return numbers
    }

    private func downloadURL(_ name: String) -> URL {
        GitHubUpdateClient.releasesURL.appendingPathComponent("download/v\(version)/\(name)")
    }
}

enum UpdateError: LocalizedError, Equatable {
    case invalidRelease, missingAsset, invalidChecksum, checksumMismatch, badSource, http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidRelease: return "无法识别版本信息，请在 GitHub 查看发布记录。"
        case .missingAsset: return "此版本缺少适配本机的安装包或校验文件。"
        case .invalidChecksum: return "未找到此安装包的有效 SHA256 校验值。"
        case .checksumMismatch: return "安装包校验失败，已丢弃下载的文件。请重新下载。"
        case .badSource: return "更新文件来源异常，已停止下载。"
        case .http(403), .http(429): return "GitHub 暂时限制了请求，请稍后再试。"
        case .http(let status): return "GitHub 请求失败（HTTP \(status)），请稍后再试。"
        }
    }
}

public struct GitHubUpdateClient: Sendable {
    public static let releasesURL = URL(string: "https://github.com/wtone/itools/releases")!
    private static let latest = URL(string: "https://api.github.com/repos/wtone/itools/releases/latest")!
    public let architecture: MacArchitecture
    private let session: URLSession

    public init(session: URLSession = URLSession(configuration: .ephemeral), architecture: MacArchitecture = .current) {
        self.session = session
        self.architecture = architecture
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let draft, prerelease: Bool
        let body: String?
        let assets: [Asset]
    }

    public func check(currentVersion: String) async throws -> UpdateCheck {
        guard let current = AppUpdate.parse(currentVersion) else { throw UpdateError.invalidRelease }
        var request = URLRequest(url: Self.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("iTools/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request, delegate: GitHubRedirects.shared)
        guard let http = response as? HTTPURLResponse, http.url == Self.latest else { throw UpdateError.badSource }
        if http.statusCode == 404 { return .noRelease }
        guard http.statusCode == 200 else { throw UpdateError.http(http.statusCode) }
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else { throw UpdateError.invalidRelease }
        guard !release.draft, !release.prerelease else { return .noRelease }
        guard release.tag_name.hasPrefix("v"),
              let update = AppUpdate(version: String(release.tag_name.dropFirst()), notes: release.body ?? "",
                                     architecture: architecture) else { throw UpdateError.invalidRelease }
        guard current.lexicographicallyPrecedes(update.components) else { return .upToDate }
        for url in [update.diskImage, update.checksums] {
            let matches = release.assets.filter { $0.name == url.lastPathComponent }
            guard matches.count == 1 else { throw UpdateError.missingAsset }
            guard matches[0].browser_download_url == url.absoluteString else { throw UpdateError.badSource }
        }
        return .available(update)
    }

    public func download(_ update: AppUpdate, into directory: URL) async throws -> URL {
        guard update.architecture == architecture else { throw UpdateError.missingAsset }
        let request = URLRequest(url: update.checksums, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let (data, response) = try await session.data(for: request, delegate: GitHubRedirects.shared)
        try GitHubRedirects.validate(response, for: update.checksums)
        let expected = try Self.checksum(for: update.fileName, in: data)
        let (temporary, imageResponse) = try await session.download(from: update.diskImage, delegate: GitHubRedirects.shared)
        var file = temporary
        defer { try? FileManager.default.removeItem(at: temporary) }
        try GitHubRedirects.validate(imageResponse, for: update.diskImage)
        guard try FileOperations.sha256(file) == expected else { throw UpdateError.checksumMismatch }
        try Task.checkCancellation()
        var attributes = URLResourceValues()
        attributes.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineDataURLKey as String: update.diskImage,
            kLSQuarantineOriginURLKey as String: update.releaseURL
        ]
        try file.setResourceValues(attributes)
        let destination = try FileOperations.uniqueURL(in: directory, name: update.fileName)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    private static func checksum(for name: String, in data: Data) throws -> String {
        guard let manifest = String(data: data, encoding: .utf8) else { throw UpdateError.invalidChecksum }
        let matches = manifest.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count == 2, fields[1] == name || fields[1] == "*" + name else { return nil }
            return fields[0].lowercased()
        }
        guard matches.count == 1, matches[0].count == 64, matches[0].allSatisfy(\.isHexDigit) else {
            throw UpdateError.invalidChecksum
        }
        return matches[0]
    }
}

private final class GitHubRedirects: NSObject, URLSessionTaskDelegate {
    static let shared = GitHubRedirects()

    private static func isAssetHost(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
            && ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host)
    }

    static func validate(_ response: URLResponse, for original: URL) throws {
        guard let http = response as? HTTPURLResponse, let url = http.url,
              url == original || isAssetHost(url) else { throw UpdateError.badSource }
        guard http.statusCode == 200 else { throw UpdateError.http(http.statusCode) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = task.originalRequest?.url?.host == "github.com" && request.url.map(Self.isAssetHost) == true
        completionHandler(allowed ? request : nil)
    }
}
