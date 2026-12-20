import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ClipboardExclusions: View {
    @Binding var rules: ClipboardService.Rules
    @State private var names = [String: String]()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("不记录这些应用")
                Spacer()
                Button("搜索并添加应用…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.allowsMultipleSelection = true
                    panel.prompt = "添加"
                    guard panel.runModal() == .OK else { return }
                    let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
                    rules.excludedApps = (rules.identifiers + ids).joined(separator: ",")
                    rules.excludedApps = rules.identifiers.joined(separator: ",")
                }
            }
            Text("排除只影响历史记录。主动使用含 {{clipboard}} 的短语时，仍可能引用从这些应用复制的未标记文字。")
                .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168))], alignment: .leading, spacing: 6) {
                ForEach(rules.identifiers, id: \.self) { id in
                    HStack {
                        Text(names[id] ?? id).lineLimit(1).truncationMode(.middle).help(id)
                        Spacer()
                        Button { rules.excludedApps = rules.identifiers.filter { $0 != id }.joined(separator: ",") } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }.buttonStyle(.plain).help("移除 " + (names[id] ?? id))
                    }.font(.system(size: 11)).padding(6).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            HoverDisclosure(title: "高级 · 手动输入 Bundle ID") {
                TextField("多个应用用英文逗号分隔", text: $rules.excludedApps).textFieldStyle(.roundedBorder)
            }.font(.system(size: 11))
        }
        .task(id: rules.identifiers) {
            let ids = rules.identifiers
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            var result = [String: String]()
            for id in ids {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    result[id] = FileManager.default.displayName(atPath: url.path)
                }
            }
            names = result
        }
    }
}
