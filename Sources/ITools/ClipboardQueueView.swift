import AppKit
import SwiftUI
import IToolsCore

struct ClipboardQueueButton: View {
    let entry: ClipEntry
    @ObservedObject var service: ClipboardService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let index = service.stack.firstIndex { $0.entry.id == entry.id }
        let title = index.map { "从粘贴队列移除第 \($0 + 1) 项" } ?? "加入粘贴队列，可按顺序添加多项"
        Button {
            if let queued = service.stack.first(where: { $0.entry.id == entry.id }) { service.removeQueued(queued.id) }
            else { service.enqueue(entry) }
        } label: {
            Group {
                if let index { Text(String(index + 1)).monospacedDigit().minimumScaleFactor(0.65) }
                else { Image(systemName: "plus") }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(index == nil ? accent : .white)
            .frame(minWidth: 22, minHeight: 22)
            .background(Capsule().fill(index == nil ? accent.opacity(0.12) : Color.blue))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).help(title)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: index)
    }
}

struct ClipboardQueueBar: View {
    @ObservedObject var service: ClipboardService
    let shortcut: String
    let paste: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.16) }

    var body: some View {
        if !service.stack.isEmpty || service.lastSent != nil {
            HStack(spacing: 8) {
                Label("队列 \(service.stackCount)", systemImage: "text.badge.checkmark")
                    .foregroundColor(accent).font(.system(size: 11, weight: .semibold)).fixedSize()
                if service.stack.isEmpty {
                    Text(service.lastSent?.entry.kind == .files ? "已发出粘贴按键，请核对附件" : "已发送粘贴按键").foregroundColor(.secondary)
                    Spacer(minLength: 0)
                } else { chips }
                if service.lastSent != nil {
                    Button("放回上一项") { service.putBack() }.fixedSize()
                        .help("仅放回队首，已粘贴的内容不变")
                }
                if !service.stack.isEmpty {
                    Button("粘贴下一项 " + shortcut, action: paste).foregroundColor(accent).fixedSize()
                } else {
                    Button { service.dismissLastSent() } label: {
                        Image(systemName: "xmark").frame(width: 18, height: 20)
                    }.help("收起队列")
                }
            }
            .font(.system(size: 11)).buttonStyle(.plain).lineLimit(1)
            .padding(.horizontal, 9).frame(height: 36)
            .background(accent.opacity(0.08)).cornerRadius(9)
            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -5)))
        }
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            GlassScrollView(.horizontal, showsIndicators: false, horizontalWheel: true) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(service.stack.enumerated()), id: \.element.id) { index, item in
                        chip(item, index: index)
                            .id(item.id)
                            .transition(reduceMotion ? .identity : .asymmetric(
                                insertion: .opacity.combined(with: .offset(x: 16)),
                                removal: .opacity.combined(with: .offset(x: -16))))
                    }
                }
                .animation(motion, value: service.stack.map(\.id))
            }
            .onChange(of: service.stack.first?.id) { id in
                if let id { withAnimation(motion) { proxy.scrollTo(id, anchor: .leading) } }
            }
        }
    }

    private func chip(_ item: ClipboardService.QueuedClip, index: Int) -> some View {
        HStack(spacing: 4) {
            Text("\(index + 1)").fontWeight(.semibold).monospacedDigit().foregroundColor(accent)
            Text(item.entry.queuePreview).frame(maxWidth: item.entry.kind == .files ? 138 : 82, alignment: .leading)
            if index > 0 {
                Button { service.moveEarlier(item.id) } label: {
                    Image(systemName: "chevron.left").frame(width: 17, height: 22).contentShape(Rectangle())
                }.help("将第 \(index + 1) 项提前一位").accessibilityLabel("将第 \(index + 1) 项提前一位")
            }
            Button { service.removeQueued(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                    .frame(width: 17, height: 22).contentShape(Rectangle())
            }.help("移除第 \(index + 1) 项").accessibilityLabel("移除第 \(index + 1) 项")
        }
        .padding(.leading, 7).padding(.trailing, 3).frame(height: 26)
        .background(ClipboardPanelPalette.cardFill.opacity(0.9)).cornerRadius(7)
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(index == 0 ? accent.opacity(0.5) : Color.clear))
        .help((index == 0 ? "下一项　" : "") + item.entry.queuePreview + (item.entry.kind == .files ? "\n右键查看完整路径" : ""))
        .contextMenu { ClipboardAttachmentPaths(entry: item.entry) }
    }
}

extension ClipEntry {
    var queuePreview: String {
        let preview = String(previewText().prefix(52)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return preview.isEmpty ? "空白字符" : preview
    }
}

final class ClipboardQueueProgress: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private var timeout: DispatchWorkItem?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 330, height: 42),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        backgroundColor = .clear; isOpaque = false; hasShadow = true
        level = .floating; canHide = false; hidesOnDeactivate = false
        isReleasedWhenClosed = false; sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        animationBehavior = .none
    }

    func present(next: ClipEntry?, count: Int, lastSent: ClipKind?, restore: @escaping () -> Void) {
        timeout?.cancel()
        let content = HStack(spacing: 9) {
            Image(systemName: "text.badge.checkmark").foregroundColor(accent)
            VStack(alignment: .leading, spacing: 1) {
                if lastSent == .files { Text("已发出粘贴按键，请核对附件") }
                if let next { Text("剩 \(count) 项 · 下一项  " + next.queuePreview) }
                else if lastSent != .files { Text("已发送粘贴按键") }
            }.lineLimit(1)
            Spacer(minLength: 0)
            if lastSent != nil {
                Button("放回上一项", action: restore)
                    .buttonStyle(.plain).foregroundColor(accent).fixedSize().help("仅放回队首，不修改目标应用内容")
            }
            Button { [weak self] in self?.dismiss() } label: {
                Image(systemName: "xmark").frame(width: 18, height: 22)
            }.buttonStyle(.plain).accessibilityLabel("关闭队列提示")
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12).frame(width: 330, height: 42)
        .background(ClipboardPanelPalette.cardFill).clipShape(RoundedRectangle(cornerRadius: 13))
        let view = NSHostingView(rootView: content)
        contentView = view
        if let visible = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
            setFrameOrigin(NSPoint(x: floor(visible.midX - frame.width / 2), y: visible.minY + 16))
        }
        orderFrontRegardless()
        ClipboardMotion.slide(view, entering: true, horizontal: true)
        let hide = DispatchWorkItem { [weak self] in self?.dismiss() }
        timeout = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: hide)
    }

    func dismiss() {
        timeout?.cancel(); timeout = nil
        orderOut(nil); contentView = nil
    }
}
