import Darwin
import Foundation
import IToolsCore

struct RecordingRecovery: Codable, Identifiable, Equatable {
    private struct Identity: Codable, Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: time_t
        let nanoseconds: Int

        init?(_ file: URL) {
            var info = stat()
            guard file.isFileURL, lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    let file: URL
    let other: URL?
    private let identity: Identity?
    var id: URL { file }
    // Recheck playback after each launch instead of trusting a stored flag.
    private enum CodingKeys: String, CodingKey { case file, other, identity }
    var playable = false
    var isOriginal: Bool { identity != nil && identity == Identity(file) }
    var date: Date? { identity.map { Date(timeIntervalSince1970: Double($0.modified)) } }

    init(_ file: URL, playable: Bool = false, other: URL? = nil) {
        self.file = file
        self.other = other
        identity = other == nil ? Identity(file) : nil
        self.playable = playable && identity != nil
    }

    func copy(to target: URL) throws {
        guard playable, isOriginal else { throw UserFacingError("原件已变化或无法确认可播放，请在访达中核对。") }
        guard !AdvancedFiles.exists(target) else { throw UserFacingError("请使用新文件名，原件和已有文件不会被覆盖。") }
        try FileManager.default.copyItem(at: file, to: target)
    }
}
