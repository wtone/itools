import Darwin
import Foundation

/// Captured when the save panel returns, before permissions, setup or countdown.
public struct RecordingDestination {
    public let url: URL
    private let original: stat?

    public init(_ url: URL) throws {
        self.url = url
        original = try Self.inspect(url)
        if let original, original.st_mode & S_IFMT != S_IFREG {
            throw FileTaskError("请选择普通文件或新的文件名，不能替换文件夹或符号链接。")
        }
    }

    private static func inspect(_ url: URL) throws -> stat? {
        var info = stat()
        if lstat(url.path, &info) == 0 { return info }
        if errno == ENOENT { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private func matches(_ info: stat?, afterRename: Bool = false) -> Bool {
        guard let original, let info else { return false }
        // A rename may change ctime. Identity, length and mtime must still match after the swap.
        return original.st_dev == info.st_dev && original.st_ino == info.st_ino &&
            original.st_mode == info.st_mode && original.st_size == info.st_size &&
            original.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec &&
            original.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec &&
            (afterRename || (original.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec &&
                             original.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec))
    }

    public enum Result { case saved, changed, checkBothFiles }

    public func save(_ file: URL) throws -> Result {
        if original == nil {
            guard renamex_np(file.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { return .changed }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return .saved
        }
        guard matches(try Self.inspect(url)) else { return .changed }
        // An ordinary overwrite could destroy a file put here between inspection and rename.
        guard renamex_np(file.path, url.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard matches(try? Self.inspect(file), afterRename: true) else {
            return renamex_np(file.path, url.path, UInt32(RENAME_SWAP)) == 0 ? .changed : .checkBothFiles
        }
        return unlink(file.path) == 0 ? .saved : .checkBothFiles
    }
}
