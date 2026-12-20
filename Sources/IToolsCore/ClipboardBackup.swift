import Darwin
import Foundation

public struct ClipboardBackup {
    private static let maxEntries = 5000
    private static let maxEntryBytes = 10 * 1024 * 1024
    private static let maxFileBytes = 150 * 1024 * 1024
    private let snapshot: [ClipEntry]
    private let volumes: [Range<Int>]
    public let files: [URL]

    private static func validate(_ entries: [ClipEntry]) throws {
        if let index = entries.firstIndex(where: { $0.byteCount > maxEntryBytes }) {
            throw FileTaskError("第 \(index + 1) 条记录超过单项 10 MiB 限制。")
        }
    }

    public static func read(_ file: URL) throws -> [ClipEntry] {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxFileBytes else { throw FileTaskError("导入文件超过 150 MiB。") }
        let data = try Data(contentsOf: file)
        guard data.count <= maxFileBytes else { throw FileTaskError("导入文件超过 150 MiB。") }
        let entries = try JSONDecoder().decode([ClipEntry].self, from: data)
        guard entries.count <= maxEntries else { throw FileTaskError("每卷最多导入 5000 条记录。") }
        try validate(entries)
        return entries
    }

    public init(_ snapshot: [ClipEntry], destination: URL) throws {
        try Self.validate(snapshot)
        self.snapshot = snapshot
        var ranges: [Range<Int>] = []
        let encoder = JSONEncoder()
        // Account for both array brackets and the commas between encoded entries.
        var start = 0, bytes = 2
        for (index, entry) in snapshot.enumerated() {
            let size = try encoder.encode(entry).count
            guard size + 2 <= Self.maxFileBytes else {
                throw FileTaskError("第 \(index + 1) 条记录编码后超过单卷 150 MiB 限制。")
            }
            if index - start == Self.maxEntries || (index > start && bytes + 1 + size > Self.maxFileBytes) {
                ranges.append(start..<index)
                start = index
                bytes = 2
            }
            bytes += size + (index == start ? 0 : 1)
        }
        ranges.append(start..<snapshot.count)
        volumes = ranges
        if ranges.count == 1 {
            files = [destination]
        } else {
            let stem = destination.deletingPathExtension().lastPathComponent
            files = ranges.indices.map { index in
                let suffix = String(format: "-%03d-of-%03d.json", index + 1, ranges.count)
                return destination.deletingLastPathComponent().appendingPathComponent(stem + suffix)
            }
        }
    }

    public func write(isCancelled: () -> Bool = { Task.isCancelled }) throws {
        if let conflict = files.first(where: AdvancedFiles.exists) {
            throw FileTaskError("目标文件已存在，请改名后重试。本次未写入任何文件。\n\(conflict.path)")
        }
        let manager = FileManager.default
        let folder = files[0].deletingLastPathComponent().appendingPathComponent(".itools-backup-" + UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let temporary = folder.appendingPathComponent("part.json")
        for (index, range) in volumes.enumerated() {
            do {
                guard !isCancelled() else { throw FileTaskError("导出已取消。") }
                let data = try JSONEncoder().encode(Array(snapshot[range]))
                guard data.count <= Self.maxFileBytes else { throw FileTaskError("编码后的分卷超过 150 MiB。") }
                try data.write(to: temporary, options: .withoutOverwriting)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
                guard !isCancelled() else { throw FileTaskError("导出已取消。") }
                guard renamex_np(temporary.path, files[index].path, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST { throw FileTaskError("目标文件已存在，请改名后重试。\n\(files[index].path)") }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            } catch {
                let missing = files[index...].map(\.lastPathComponent).joined(separator: "\n")
                throw FileTaskError("\(error.localizedDescription)\n已写入 \(index)/\(files.count) 卷。以下文件未写入，请勿当作完整备份。\n\(missing)")
            }
        }
    }
}
