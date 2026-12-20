import Foundation
import Darwin
import CryptoKit

public enum FileOperationError: LocalizedError {
    case invalidName, notDirectory, conflict(String), invalidSelection
    public var errorDescription: String? {
        switch self {
        case .invalidName: return "文件名不能为空、不能是 . 或 ..，也不能包含斜杠、冒号或控制字符。"
        case .notDirectory: return "请选择一个有效文件夹。"
        case .conflict(let name): return "目标已存在：\(name)。未覆盖任何文件。"
        case .invalidSelection: return "请选择有效文件；目标不能是文件本身或其子目录。"
        }
    }
}
public struct RenameRollbackError: LocalizedError {
    public struct Item {
        public let original: URL
        fileprivate let temporary: URL
        fileprivate let destination: URL
        fileprivate let identity: stat

        fileprivate func matches(_ url: URL) -> Bool {
            var info = stat()
            return lstat(url.path, &info) == 0 && info.st_dev == identity.st_dev && info.st_ino == identity.st_ino &&
                info.st_birthtimespec.tv_sec == identity.st_birthtimespec.tv_sec &&
                info.st_birthtimespec.tv_nsec == identity.st_birthtimespec.tv_nsec
        }
        public var current: URL? { [original, temporary, destination].first(where: matches) }

        fileprivate func move(from source: URL, to target: URL) throws {
            guard matches(source) else { throw FileTaskError("项目已变化或无法访问。\n" + source.path) }
            guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw FileOperationError.conflict(target.lastPathComponent) }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }

    public let cause: String
    public let unrestored: [Item]
    public var errorDescription: String? {
        let lines = unrestored.map { $0.original.path + " → " + ($0.current?.path ?? "当前位置无法确认") }
        return "重命名失败，\(unrestored.count) 项未能恢复原名。\n" + cause + "\n" + lines.joined(separator: "\n")
    }
}

public enum FileOperations {
    public static func validateName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", name.utf8.count <= 255,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)) == nil
        else { throw FileOperationError.invalidName }
    }
    public static func uniqueURL(in directory: URL, name: String) throws -> URL {
        try validateName(name)
        let candidate = directory.appendingPathComponent(name)
        let ext = candidate.pathExtension
        let stem = ext.isEmpty ? name : candidate.deletingPathExtension().lastPathComponent
        var url = candidate; var i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(stem) \(i)" + (ext.isEmpty ? "" : ".\(ext)")); i += 1
        }
        return url
    }
    @discardableResult public static func create(in directory: URL, name: String, data: Data = Data()) throws -> URL {
        try validateName(name)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FileOperationError.notDirectory
        }
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
    @discardableResult public static func transfer(_ source: URL, to directory: URL, move: Bool) throws -> URL {
        let resolvedSource = source.resolvingSymlinksInPath().standardizedFileURL
        let resolvedDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedDirectory != resolvedSource,
              !resolvedDirectory.path.hasPrefix(resolvedSource.path + "/") else { throw FileOperationError.invalidSelection }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else { throw FileOperationError.notDirectory }
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw FileOperationError.conflict(destination.lastPathComponent) }
        if move { try FileManager.default.moveItem(at: source, to: destination) }
        else { try FileManager.default.copyItem(at: source, to: destination) }
        return destination
    }
    public static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    public static func renamePlan(_ files: [URL], prefix: String, start: Int) throws -> [(URL, URL)] {
        try validateName(prefix + String(start))
        guard start >= 0, start <= Int.max - files.count, Set(files).count == files.count else { throw FileOperationError.invalidSelection }
        return try files.enumerated().map { index, file in
            let ext = file.pathExtension
            let name = prefix + String(start + index) + (ext.isEmpty ? "" : "." + ext)
            try validateName(name)
            return (file, file.deletingLastPathComponent().appendingPathComponent(name))
        }
    }
    public static func renameConflicts(_ plan: [(URL, URL)]) -> [Int] {
        let sources = Set(plan.compactMap { $0.0 != $0.1 ? $0.0.standardizedFileURL.path : nil })
        let targets = Dictionary(grouping: plan, by: { $0.1.standardizedFileURL.path })
        return plan.indices.filter { index in
            let (source, destination) = plan[index]
            let path = destination.standardizedFileURL.path
            return source != destination && (targets[path]?.count != 1 ||
                (!sources.contains(path) && AdvancedFiles.exists(destination)))
        }
    }
    public static func executeRename(_ plan: [(URL, URL)], beforeCommit: (URL, URL) throws -> Void = { _, _ in }) throws {
        if let index = renameConflicts(plan).first {
            let destination = plan[index].1
            guard AdvancedFiles.exists(destination) else { throw FileOperationError.invalidSelection }
            throw FileOperationError.conflict(destination.lastPathComponent)
        }
        let changes = plan.filter { $0.0 != $0.1 }
        var staged: [RenameRollbackError.Item] = []
        var completed = 0
        do {
            for (source, destination) in changes {
                let temp = source.deletingLastPathComponent().appendingPathComponent(".itools-rename-" + UUID().uuidString)
                var identity = stat()
                guard lstat(source.path, &identity) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                let item = RenameRollbackError.Item(original: source, temporary: temp, destination: destination, identity: identity)
                try item.move(from: source, to: temp)
                staged.append(item)
            }
            for item in staged {
                try beforeCommit(item.temporary, item.destination)
                try item.move(from: item.temporary, to: item.destination)
                completed += 1
            }
        } catch {
            for item in staged.prefix(completed).reversed() {
                try? item.move(from: item.destination, to: item.temporary)
            }
            for item in staged.reversed() {
                try? item.move(from: item.temporary, to: item.original)
            }
            // Verify the final paths, including any files replaced by another process during rollback.
            let unrestored = staged.filter { !$0.matches($0.original) }
            if !unrestored.isEmpty { throw RenameRollbackError(cause: error.localizedDescription, unrestored: unrestored) }
            throw error
        }
    }
}
