import AppKit
import SwiftUI

final class RecordingPanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    let panel = FloatingToolPanel(title: "录屏与录音")

    init(model: AppModel) {
        self.model = model
        super.init()
        panel.delegate = self
        panel.sharingType = .none
        panel.animationBehavior = .utilityWindow
    }

    func toggle() {
        if panel.isVisible { close(); return }
        guard !RegionSelector.shared.isSelecting, RegionCaptureController.active == nil else { return }
        guard model.recordingEnabled else {
            model.navigate(.settings)
            NoticeCenter.shared.success("请先启用录屏与录音")
            return
        }
        if model.recorder.state == .preparing {
            model.recorder.controls.panel?.makeKeyAndOrderFront(nil)
            return
        }
        let page = RecordingPage(service: model.recorder, shortcuts: model.shortcuts, standalone: true,
                                 togglePanel: { [weak self] in self?.close() },
                                 editShortcuts: { [weak self] in self?.model.showShortcutSettings?(.recording) })
        let view = page.padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(InterfaceStyle.canvas)
            .buttonStyle(ToolButtonStyle())
            .onReceive(model.$recordingEnabled) { [weak self] enabled in if !enabled { self?.close() } }
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        let size = NSSize(width: 760, height: model.recorder.isActive ? 164 : 534)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        panel.place(size: size, anchor: screen.map { NSPoint(x: $0.visibleFrame.midX, y: $0.visibleFrame.midY) })
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
    }

    func close() {
        guard panel.contentView != nil else { return }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func windowWillClose(_ notification: Notification) { close() }
}
