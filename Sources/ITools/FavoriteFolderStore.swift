import Foundation
import Darwin

struct FavoriteFolderStore {
    let name: String
    private let save: ([URL], String) throws -> Void

    init(name: String = "folders.json", save: @escaping ([URL], String) throws -> Void = Storage.save) {
        self.name = name
        self.save = save
    }

    func read() throws -> [URL] {
        do { return try JSONDecoder().decode([URL].self, from: Data(contentsOf: Storage.url(name))) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func update(adding folders: [URL] = [], removing folder: URL? = nil) throws -> [URL] {
        try FileManager.default.createDirectory(at: Storage.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Atomic replacement changes the JSON inode. Both processes lock the same stable sibling instead.
        let lock = open(Storage.url(name + ".lock").path, O_CREAT | O_RDWR | O_EXLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(lock) }
        let current = try read()
        var next = current
        if let folder {
            let path = folder.standardizedFileURL.path
            next.removeAll { $0.standardizedFileURL.path == path }
        }
        var paths = Set(next.map { $0.standardizedFileURL.path })
        for url in folders where paths.insert(url.standardizedFileURL.path).inserted { next.append(url) }
        guard next != current else { return current }
        do { try save(next, name) }
        catch {
            guard (try? read()) == next else { throw error }
            NoticeCenter.shared.report(UserFacingError("常用目录已更新，但未能确认文件权限。\n\(error.localizedDescription)"))
        }
        return next
    }
}
