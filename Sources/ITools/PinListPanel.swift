import AppKit
import SwiftUI

final class PinListPanel: NSPanel {
    struct Item: Identifiable {
        let pin: PinnedImagePanel
        let hidden: Bool
        var id: Int { pin.listNumber }
        var preview: NSImage? { hidden ? nil : pin.image }
        var note: String { hidden ? "" : pin.listNote }
        var location: String {
            let screen = pin.edge.slot?.displayNumber ?? NSScreen.screens.firstIndex { $0 == pin.screen }.map { $0 + 1 }
            let display = screen.map { "显示器 \($0)" } ?? "屏幕未连接"
            let state = pin.edge.slot.map { "已收纳 · " + $0.position } ?? "显示中"
            return display + " · " + (hidden ? "已隐藏" : state)
        }
    }

    fileprivate final class Selection: ObservableObject {
        @Published var index = 0
        @Published var editing = false
    }
    private let selection = Selection()
    let items: [Item]
    var selected: Item { items[selection.index] }
    var onClose: (() -> Void)?
    var reveal: ((PinnedImagePanel) -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(pins: [PinnedImagePanel], hidden: Set<ObjectIdentifier>) {
        items = pins.map { Item(pin: $0, hidden: hidden.contains(ObjectIdentifier($0)) || !$0.isVisible) }
        let size = CGSize(width: 372, height: CGFloat(min(pins.count, 6) * 62 + 56))
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .titled, .closable],
                   backing: .buffered, defer: false)
        title = "贴图清单"
        isReleasedWhenClosed = false
        sharingType = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = NSHostingView(rootView: PinListView(items: items, selection: selection,
                                                         show: { [weak self] in self?.showSelected() }))
        let point = NSEvent.mouseLocation
        if let visible = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame {
            setFrameOrigin(CGPoint(x: min(visible.maxX - frame.width, max(visible.minX, point.x - 50)),
                                   y: min(visible.maxY - frame.height, max(visible.minY, point.y - frame.height - 10))))
        }
    }

    private func showSelected() {
        let pin = selected.pin
        close()
        reveal?(pin)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if event.keyCode == 53 {
                if selection.editing { selection.editing = false } else { close() }
                return
            }
            if !selection.editing && !(firstResponder is NSTextView) {
                switch event.keyCode {
                case 125, 126:
                    selection.index = (selection.index + (event.keyCode == 125 ? 1 : -1) + items.count) % items.count
                    return
                case 36, 76:
                    if !event.isARepeat { showSelected() }
                    return
                default: break
                }
            }
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        if isVisible && onClose != nil { close() }
    }

    override func close() {
        let didClose = onClose
        onClose = nil
        super.close()
        didClose?()
    }
}

private struct PinListView: View {
    let items: [PinListPanel.Item]
    @ObservedObject var selection: PinListPanel.Selection
    let show: () -> Void
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item, index: index).id(index)
                        }
                    }
                }.onChange(of: selection.index) { index in proxy.scrollTo(index) }
            }
            Divider()
            Text("↑ ↓ 选择　↩ 显示　Esc 关闭").font(.system(size: 11, weight: .medium))
                .padding(.top, 7)
            Text(items.contains(where: \.hidden) ? "隐藏的贴图不显示预览和备注" : "备注仅保留到贴图关闭")
                .font(.system(size: 11)).foregroundColor(.secondary).padding(.bottom, 4)
        }
        .padding(6)
    }

    private func row(_ item: PinListPanel.Item, index: Int) -> some View {
        let selected = index == selection.index
        return HStack(spacing: 10) {
            Group {
                if let preview = item.preview {
                    Image(nsImage: preview).resizable().scaledToFit().accessibilityHidden(true)
                } else {
                    Image(systemName: "eye.slash").foregroundColor(.secondary)
                }
            }.frame(width: 58, height: 44).background(Color.primary.opacity(0.05)).cornerRadius(6)
            VStack(alignment: .leading, spacing: 4) {
                if selected && selection.editing && !item.hidden {
                    TextField("临时备注", text: Binding(get: { item.pin.listNote }, set: { item.pin.listNote = $0 }))
                        .focused($noteFocused).onAppear { noteFocused = true }
                        .onSubmit { selection.editing = false }
                } else {
                    Text("#\(item.id)  " + (item.note.isEmpty ? (item.pin.temporary ? "临时贴图" : "贴图") : item.note))
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                Text(item.location).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !item.hidden {
                Button {
                    selection.editing = !(selected && selection.editing)
                    selection.index = index
                } label: {
                    Image(systemName: selected && selection.editing ? "checkmark" : "pencil").frame(width: 22, height: 28)
                }.buttonStyle(.plain).help("临时备注随贴图关闭清除").accessibilityLabel("编辑贴图 \(item.id) 的临时备注")
            }
            Button {
                selection.index = index
                show()
            } label: {
                Image(systemName: "arrow.up.forward.square").frame(width: 24, height: 28)
            }.buttonStyle(.plain).foregroundColor(accent).help("显示这张贴图").accessibilityLabel("显示贴图 \(item.id)")
        }
        .padding(.horizontal, 10).frame(height: 58)
        .background(selected ? accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onTapGesture {
            if !selected || !selection.editing {
                selection.editing = false
                selection.index = index
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.vertical, 2)
    }
}
