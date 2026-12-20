import Foundation
import CryptoKit

public enum ClipKind: String, Codable, CaseIterable { case text, image, files }
public struct ClipRepresentation: Codable, Equatable {
    public var type: String
    public var data: Data
    public init(type: String, data: Data) { self.type = type; self.data = data }
}
public struct ClipEntry: Codable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var kind: ClipKind
    public var text: String
    public var source: String
    public var pinned: Bool
    public var group: String
    private var content: ClipContent
    private enum CodingKeys: String, CodingKey {
        case id, date, kind, text, source, pinned, group
        case content = "payload"
    }
    public var payload: [ClipRepresentation] {
        get { content.payload }
        set { content = ClipContent(newValue) }
    }
    public var fingerprint: String { content.fingerprint }
    public init(kind: ClipKind, text: String, source: String, payload: [ClipRepresentation], date: Date = Date()) {
        id = UUID(); self.date = date; self.kind = kind; self.text = text
        self.source = source; self.content = ClipContent(payload); pinned = false; group = ""
    }
    public var byteCount: Int { payload.reduce(0) { $0 + $1.data.count } + text.utf8.count }
    public var fileURLs: [URL]? {
        guard kind == .files, payload.count == 1, let first = payload.first, first.type == "com.itools.file-list",
              let paths = try? JSONDecoder().decode([String].self, from: first.data), !paths.isEmpty else { return nil }
        let urls = paths.compactMap(URL.init(string:))
        guard urls.count == paths.count, urls.allSatisfy(\.isFileURL) else { return nil }
        return urls
    }
    fileprivate mutating func keepOrganization(of existing: ClipEntry) {
        id = existing.id
        pinned = existing.pinned
        group = existing.group
    }
    fileprivate var validBackupContent: Bool {
        guard let first = payload.first else { return false }
        switch kind {
        case .text:
            let types = Set(payload.map(\.type))
            return types.count == payload.count && types.isSubset(of: ["public.utf8-plain-text", "public.rtf", "public.html"]) &&
                payload.first(where: { $0.type == "public.utf8-plain-text" })?.data == Data(text.utf8)
        case .files:
            return fileURLs?.map(\.lastPathComponent).joined(separator: "\n") == text
        case .image:
            return payload.count == 1 && ["public.png", "public.tiff"].contains(first.type) && !first.data.isEmpty
        }
    }
}

// Copies share immutable bytes and their lazy digest. Replacing any representation creates new content.
private final class ClipContent: Codable, Equatable {
    let payload: [ClipRepresentation]
    private let lock = NSLock()
    private var cachedFingerprint: String?

    init(_ payload: [ClipRepresentation]) { self.payload = payload }
    init(from decoder: Decoder) throws { payload = try [ClipRepresentation](from: decoder) }
    func encode(to encoder: Encoder) throws { try payload.encode(to: encoder) }
    static func == (lhs: ClipContent, rhs: ClipContent) -> Bool { lhs === rhs || lhs.payload == rhs.payload }

    var fingerprint: String {
        lock.lock(); defer { lock.unlock() }
        if let cachedFingerprint { return cachedFingerprint }
        var hash = SHA256()
        for part in payload.sorted(by: { $0.type < $1.type }) {
            // Length-prefix the fields so different type/data boundaries cannot collide.
            for field in [Data(part.type.utf8), part.data] {
                var length = UInt64(field.count).bigEndian
                withUnsafeBytes(of: &length) { hash.update(data: Data($0)) }
                hash.update(data: field)
            }
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        cachedFingerprint = digest
        return digest
    }
}
public struct HistoryMerge: Equatable {
    public let entries: [ClipEntry]
    public let added: Int
    public let updated: Int
    public let notRetained: Int
    public let skipped: Int
    public let removed: Int
}
public struct HistoryPolicy {
    public var maxCount: Int
    public var maxBytes: Int
    public var retentionDays: Int
    public init(maxCount: Int = 300, maxBytes: Int = 100 * 1024 * 1024, retentionDays: Int = 30) {
        self.maxCount = maxCount; self.maxBytes = maxBytes; self.retentionDays = retentionDays
    }
    public func prune(_ entries: [ClipEntry], now: Date = Date()) -> [ClipEntry] {
        // Pins survive automatic expiration. Quotas for new history include pinned storage.
        let pins = entries.filter(\.pinned)
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400)
        var output = pins
        var size = pins.reduce(0) { $0 + $1.byteCount }
        for entry in entries.filter({ !$0.pinned && (retentionDays == 0 || $0.date >= cutoff) }).sorted(by: { $0.date > $1.date }) {
            guard output.count < maxCount, size + entry.byteCount <= maxBytes else { continue }
            output.append(entry); size += entry.byteCount
        }
        return output.sorted { $0.date > $1.date }
    }
    public func adding(_ entry: ClipEntry, to existing: [ClipEntry], now: Date = Date()) -> [ClipEntry] {
        recording(entry, in: existing, now: now).entries
    }
    public func recording(_ entry: ClipEntry, in existing: [ClipEntry], now: Date = Date()) -> (entries: [ClipEntry], retained: Bool) {
        var next = entry
        let fingerprint = entry.fingerprint
        var match: ClipEntry?
        let previous = existing.filter { item in
            guard item.fingerprint == fingerprint else { return true }
            if match == nil { match = item }
            return false
        }
        if let old = match { next.keepOrganization(of: old) }
        let result = prune([next] + previous, now: now)
        return (result, result.contains { $0.id == next.id })
    }
    public func merging(_ imported: [ClipEntry], into existing: [ClipEntry], now: Date = Date()) -> HistoryMerge {
        var combined = existing
        var positions = [String: Int]()
        var identities = [UUID: String]()
        for (index, item) in existing.enumerated() {
            let key = item.fingerprint
            positions[key] = index
            identities[item.id] = key
        }
        let localIDs = Set(identities.keys)
        var replacements = Set<UUID>()
        var skipped = 0
        for var item in imported.sorted(by: { $0.date > $1.date }) {
            guard item.validBackupContent else { skipped += 1; continue }
            let key = item.fingerprint
            if let previous = identities[item.id], previous != key { skipped += 1; continue }
            if let index = positions[key] {
                guard item.date > combined[index].date else { continue }
                item.keepOrganization(of: combined[index])
                replacements.insert(item.id)
                combined[index] = item
            } else {
                positions[key] = combined.count
                identities[item.id] = key
                combined.append(item)
            }
        }
        let entries = prune(combined, now: now)
        let retained = Set(entries.map(\.id))
        let added = retained.subtracting(localIDs).count
        let updated = retained.intersection(replacements).count
        return HistoryMerge(entries: entries, added: added, updated: updated,
                            notRetained: imported.count - added - updated - skipped,
                            skipped: skipped, removed: localIDs.subtracting(retained).count)
    }
}
public struct Snippet: Codable, Identifiable {
    public var id: UUID
    public var title: String
    public var body: String
    public var group: String
    public init(title: String, body: String, group: String = "常用") {
        id = UUID(); self.title = title; self.body = body; self.group = group
    }
    public func expanded(clipboard: String, date: Date = Date()) -> String {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date); formatter.dateFormat = "HH:mm"
        return body.replacingOccurrences(of: "{{date}}", with: day)
            .replacingOccurrences(of: "{{time}}", with: formatter.string(from: date))
            .replacingOccurrences(of: "{{clipboard}}", with: clipboard)
    }
}
