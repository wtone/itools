import SwiftUI
import IToolsCore

struct ClipboardPanelSettingsView: View {
    @ObservedObject var preferences: ClipboardPanelPreferences
    @ObservedObject var shortcuts: ShortcutManager
    let open: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Button { open(false) } label: {
                    HStack { Text("打开历史"); ShortcutBadge(keys: shortcuts.hint("quick.clipboard")) }
                }
                Button { open(true) } label: {
                    HStack { Text("快捷短语"); ShortcutBadge(keys: shortcuts.hint("clipboard.snippets")) }
                }
                Spacer()
                Picker("排列", selection: $preferences.layout) {
                    ForEach(ClipboardLayout.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 198)
            }
            Divider()
            HStack(spacing: 22) {
                Picker("前九项", selection: $preferences.numberModifier) {
                    ForEach(ClipboardNumberModifier.allCases, id: \.self) { Text($0.rawValue) }
                }
                Picker("数字键或回车", selection: $preferences.quickUse) {
                    ForEach(ClipboardQuickUse.allCases, id: \.self) { Text($0.rawValue) }
                }
            }
            HStack(spacing: 7) {
                ShortcutBadge(keys: preferences.numberModifier.symbol + "1–9"); Text("选取前九项")
                Spacer()
                ShortcutBadge(keys: "⌘F"); Text("搜索")
                Spacer()
                ShortcutBadge(keys: "空格"); Text("贴出悬停图片")
                Spacer()
                ShortcutBadge(keys: "⌘T"); Text("贴出选中图片")
                Spacer()
                ShortcutBadge(keys: "⌘P"); Text("收藏")
            }.font(.system(size: 11)).foregroundColor(InterfaceStyle.secondary)
            HoverDisclosure(title: "更多操作说明") {
                VStack(alignment: .leading, spacing: 5) {
                    Text("单击复制，双击粘贴。直接粘贴需要辅助功能权限，会返回之前使用的应用。")
                    Text("搜索时按 ↓ 或 Esc 返回列表。悬停类型可筛选，横向卡片支持滚轮左右浏览。")
                    if let keys = shortcuts.hint("clipboard.next") {
                        HStack { ShortcutBadge(keys: keys); Text("粘贴队列下一项") }
                    }
                }.font(.system(size: 12)).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }.font(.system(size: 12))
        }
    }
}
