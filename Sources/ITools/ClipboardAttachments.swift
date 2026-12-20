import AppKit
import SwiftUI
import IToolsCore

extension ClipboardService {
    // Use the unfiltered history so narrowing a search doesn't hide the folder of a matching file.
    var repeatedFileNames: Set<String> {
        var seen = Set<String>(), repeated = Set<String>()
        for entry in entries where entry.kind == .files {
            for name in entry.text.split(separator: "\n") {
                let key = name.lowercased()
                if !seen.insert(key).inserted { repeated.insert(key) }
            }
        }
        return repeated
    }
}

extension ClipEntry {
    // Cards keep unique names compact. Previews and queued items retain context even after history removal.
    func previewText(showFoldersFor repeated: Set<String>? = nil) -> String {
        guard kind == .files, repeated?.isEmpty != true, let urls = fileURLs else { return text }
        return urls.map { url in
            let name = url.lastPathComponent
            if let repeated, !repeated.contains(name.lowercased()) { return name }
            let folder = url.deletingLastPathComponent().lastPathComponent
            return (folder == "/" || folder.isEmpty ? "根目录" : folder) + " › " + name
        }.joined(separator: "\n")
    }
}

struct ClipboardAttachmentPaths: View {
    let entry: ClipEntry

    var body: some View {
        if entry.kind == .files {
            Button("查看完整路径…") {
                guard let alert = pathAlert() else { NoticeCenter.shared.report(UserFacingError("无法读取文件路径")); return }
                alert.runModal()
            }
        }
    }

    func pathAlert() -> NSAlert? {
        guard let urls = entry.fileURLs else { return nil }
        let alert = NSAlert()
        alert.messageText = "附件完整路径（\(urls.count)）"
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 160)
        guard let text = scroll.documentView as? NSTextView else { return nil }
        text.isEditable = false
        text.isRichText = false
        text.string = urls.map(\.path).joined(separator: "\n\n")
        alert.accessoryView = scroll
        alert.addButton(withTitle: "关闭")
        alert.window.sharingType = .none
        return alert
    }
}
