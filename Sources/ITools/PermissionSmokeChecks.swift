import AppKit
import AVFoundation
import IToolsCore
import SwiftUI

enum PermissionSmokeChecks {
    static func run(mainWindow: NSWindow, destination: URL, completion: @escaping (Error?) -> Void) {
        let center = PermissionCenter.shared
        let original = center.readStatus
        let originalContinue = center.onContinue
        var continued: [PermissionReturn] = []
        center.onContinue = { task, _ in continued.append(task) }
        let clipboardCount = NSPasteboard.general.changeCount
        func finish(_ error: Error?) {
            center.close(); center.onContinue = originalContinue; center.readStatus = original; center.refresh(); completion(error)
        }
        func require(_ value: Bool, _ message: String) throws {
            if !value { throw UserFacingError("Permission smoke: " + message) }
        }
        do {
            let suite = "app.itools.mac.signing-check." + UUID().uuidString
            guard let defaults = UserDefaults(suiteName: suite) else { throw UserFacingError("Permission smoke: preferences") }
            defer { defaults.removePersistentDomain(forName: suite) }
            let identity = SigningIdentity.current()
            try require(identity.fingerprint?.count == 64, "running app signature missing")
            let first = SigningDiagnostics(identity: identity, defaults: defaults)
            try require(first.comparison == .first && SigningDiagnostics(identity: identity, defaults: defaults).comparison == .first,
                        "read-only check wrote launch history")
            first.recordLaunch(in: defaults)
            let unknown = SigningDiagnostics(identity: .init(kind: .unknown, fingerprint: nil), defaults: defaults)
            unknown.recordLaunch(in: defaults)
            try require(unknown.comparison == .unavailable && SigningDiagnostics(identity: identity, defaults: defaults).comparison == .unchanged,
                        "unknown identity lost launch history")
            let other = SigningDiagnostics(identity: .init(kind: .adHoc, fingerprint: "new-build"), defaults: defaults)
            try require(other.comparison == .changed, "signing change not detected")
            other.recordLaunch(in: defaults)
            try require(SigningDiagnostics(identity: other.identity, defaults: defaults).comparison == .unchanged, "stale signing warning")
            print("PASS: running signature, first launch, read-only diagnostics, stable identity, unknown identity and replacement")
            center.readStatus = { (false, false, false, .denied) }
            let service = ClipboardService()
            let entry = ClipEntry(kind: .text, text: "iTools permission test; do not paste", source: "Own smoke fixture", payload: [])
            try require(!service.copy(entry, paste: true), "denied paste accepted")
            let firstWindow = center.windowForChecks
            try require(firstWindow?.isVisible == true, "guidance window hidden")
            service.enqueue(entry); service.pasteNext()
            try require(service.stackCount == 1, "denied paste consumed queue head")
            try require(center.windowForChecks === firstWindow, "duplicate permission window created")
            try require(NSPasteboard.general.changeCount == clipboardCount, "denied paste changed user's clipboard")
            guard let window = firstWindow, let view = window.contentView else { throw UserFacingError("Permission smoke: no window") }
            // Let the main dispatch queue process application activation notifications. A nested
            // RunLoop inside the previous test's main-queue block cannot drain that queue.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSApp.activate(ignoringOtherApps: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    do {
                        mainWindow.orderFront(nil); window.makeKeyAndOrderFront(nil)
                        print("Permission presentation: visible=\(window.isVisible), key=\(window.isKeyWindow), canBecomeKey=\(window.canBecomeKey), appActive=\(NSApp.isActive), levels=\(window.level.rawValue)/\(mainWindow.level.rawValue)")
                        try require(window.level.rawValue > mainWindow.level.rawValue && window.isKeyWindow, "guidance can be covered by main window")
                        try require(window.hidesOnDeactivate, "guidance would stay in front of System Settings")
                        view.layoutSubtreeIfNeeded()
                        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: bitmap)
                            try bitmap.representation(using: .png, properties: [:])?.write(to: destination.appendingPathComponent("permission-guide.png"))
                        }
                        // Refresh checks do not replay the denied operation, emit keystrokes or consume the queue.
                        center.readStatus = { (true, false, true, .authorized) }; center.refresh()
                        try require(!center.allowed, "AX authorization incorrectly implies event posting")
                        center.continueTask()
                        try require(continued.isEmpty && center.nextStep == .clipboard, "denied task continued or was lost")
                        center.readStatus = { (true, true, true, .authorized) }; center.refresh()
                        try require(center.allowed && service.stackCount == 1, "grant did not refresh or replayed a paste")
                        try require(continued.isEmpty, "grant continued automatically")
                        center.continueTask(); center.continueTask()
                        try require(continued == [.clipboard] && !window.isVisible && service.stackCount == 1, "clipboard return was not single-use")
                        center.show(.screen, operation: "区域截图", next: .select)
                        center.didReturnToApp()
                        center.show(.screen, operation: "屏幕文字识别", next: .text)
                        center.continueTask()
                        center.show(.microphone, operation: "录音", next: .audio)
                        center.close(); center.continueTask()
                        center.show(.screen); center.continueTask()
                        try require(continued == [.clipboard, .text], "stale, cancelled or settings-only continuation")
                        try require(PermissionHelpView(center: center, english: false).mainAction == "打开系统设置", "settings-only guide cannot manage an existing grant")
                        center.show(.screen, operation: "区域截图", next: .select, afterRestart: true)
                        center.continueTask()
                        try require(continued.last == .capture, "relaunch tried to select in a different application")
                        center.readStatus = { (true, false, true, .authorized) }
                        center.show(.accessibility, operation: PermissionReturn.lock.operation, next: .lock, afterRestart: true)
                        try require(!center.allowed, "lock screen lost event posting check after relaunch")
                        for (step, title) in [(PermissionReturn.clipboard, "Paste directly"), (.lock, "Lock screen"),
                                              (.files, "Show hidden files"), (.layout, "Window layout"), (.tools, "Clean screen"),
                                              (.select, "Select an area"), (.recording, "Record screen")] {
                            for operation in [step.operation, title] {
                                let count = continued.count
                                center.readStatus = { (true, false, false, .denied) }
                                center.show(step.kind, operation: operation, next: step)
                                let canContinue = step == .layout || step == .tools
                                try require(center.allowed == canContinue, "wrong permission for " + operation)
                                if !canContinue {
                                    center.continueTask()
                                    try require(continued.count == count, "granted with missing access for " + operation)
                                }
                                center.readStatus = { (true, true, true, .authorized) }
                                center.continueTask()
                                try require(continued.count == count + 1 && continued.last == step, "wrong return for " + operation)
                            }
                        }
                        center.readStatus = { (false, false, false, .notDetermined) }
                        center.show(.microphone)
                        let guideZH = PermissionHelpView(center: center, english: false)
                        try require(guideZH.mainAction == "请求麦克风权限", "first microphone prompt points to settings")
                        center.readStatus = { (false, false, false, .denied) }; center.refresh()
                        try require(guideZH.mainAction == "打开系统设置", "denied microphone tries to ask again")
                        center.readStatus = { (false, false, false, .restricted) }; center.refresh()
                        try require(guideZH.mainAction == nil, "restricted microphone offers an unavailable action")
                        center.show(.automation)
                        try require(!center.allowed && guideZH.steps.contains { $0.contains("System Events") }, "automation guide assumes a global grant")
                        center.show(.screen, operation: "区域截图", next: .select)
                        try require(guideZH.steps.first?.contains(PermissionKind.screen.systemTitle) == true, "missing screen settings route")
                        if #available(macOS 14, *) {
                            try require(guideZH.steps.contains { $0.contains("仅系统录音") }, "missing audio-only warning")
                        }
                        let count = continued.count
                        try checkDragGuide(center, destination: destination)
                        try require(continued.count == count, "returning from the drag guide repeated a task")
                        for granted in [false, true] {
                            center.readStatus = { (true, true, granted, .authorized) }
                            center.show(.screen, operation: "Record screen", next: .recording)
                            let guide = NSHostingView(rootView: PermissionHelpView(center: center, english: true))
                            guide.frame = view.bounds
                            guide.layoutSubtreeIfNeeded()
                            if let bitmap = guide.bitmapImageRepForCachingDisplay(in: guide.bounds) {
                                guide.cacheDisplay(in: guide.bounds, to: bitmap)
                                let name = granted ? "permission-continue-en.png" : "permission-guide-en.png"
                                try bitmap.representation(using: .png, properties: [:])?.write(to: destination.appendingPathComponent(name))
                            }
                        }
                        print("PASS: translated permission labels preserve the required access and original destination")
                        print("PASS: permission return requires explicit confirmation, replaces earlier requests and cancels safely")
                        try require(NSPasteboard.general.changeCount == clipboardCount, "refresh posted/changed clipboard")
                        print("PASS: single frontmost permission guide; separate AX/event-posting checks; live refresh without replay; denied paste preserves clipboard and queue; no actual permission requests or keystrokes")
                        finish(nil)
                    } catch { finish(error) }
                }
            }
        } catch { finish(error) }
    }

    private static func checkDragGuide(_ center: PermissionCenter, destination: URL) throws {
        func icon(in view: NSView) -> PermissionAppIcon? {
            if let image = view as? PermissionAppIcon { return image }
            return view.subviews.compactMap { icon(in: $0) }.first
        }
        for kind in [PermissionKind.screen, .accessibility] {
            center.readStatus = { (false, false, false, .denied) }
            center.show(kind, next: kind == .screen ? .select : .layout)
            center.openSettings(requestScreen: {}, open: { $0.query == kind.pane })
            guard center.visitingSettings, center.windowForChecks?.isVisible == false,
                  let panel = center.dragPanel, !panel.canBecomeKey, !panel.hidesOnDeactivate,
                  panel.styleMask.contains(.nonactivatingPanel), let view = panel.contentView else {
                throw UserFacingError("Permission smoke: missing nonactivating drag guide")
            }
            let visible = NSRect(x: -1440, y: 0, width: 1440, height: 960)
            let settings = NSRect(x: -1200, y: 180, width: 740, height: 750)
            let frame = NSRect(origin: PermissionDragPanel.origin(size: panel.frame.size, settings: settings, visible: visible), size: panel.frame.size)
            guard visible.contains(frame), frame.maxY < settings.minY else { throw UserFacingError("Permission smoke: panel misplaced") }
            panel.center(); panel.orderFrontRegardless()
            view.layoutSubtreeIfNeeded()
            guard let image = icon(in: view), image.bounds.width >= 48,
                  view.hitTest(image.convert(NSPoint(x: image.bounds.midX, y: image.bounds.midY), to: view)) === image,
                  let file = image.dragItem().item as? URL, file == Bundle.main.bundleURL, file.isFileURL else {
                throw UserFacingError("Permission smoke: wrong drag target or file URL")
            }
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: destination.appendingPathComponent("permission-drag-\(kind.rawValue).png"))
            }
            center.checkAfterDrag()
            guard !panel.isVisible, !center.visitingSettings, !center.allowed, !center.feedback.isEmpty else {
                throw UserFacingError("Permission smoke: drag incorrectly counted as authorization")
            }
            center.openSettings(requestScreen: {}, open: { _ in true })
            center.readStatus = { (true, true, true, .authorized) }
            center.checkAfterDrag()
            guard center.allowed, center.dragPanel == nil, center.feedback.isEmpty, center.nextStep != nil else {
                throw UserFacingError("Permission smoke: failed to recheck access")
            }
        }
        center.readStatus = { (false, false, false, .denied) }
        for kind in [PermissionKind.automation, .microphone] {
            center.show(kind); center.openSettings(open: { _ in true })
            guard center.dragPanel == nil else { throw UserFacingError("Permission smoke: unsupported drag target") }
        }
        center.show(.screen); center.openSettings(requestScreen: {}, open: { _ in false })
        guard !center.visitingSettings, !center.feedback.isEmpty, center.dragPanel == nil else {
            throw UserFacingError("Permission smoke: failed pane launch left floating guidance")
        }
        print("PASS: screen and accessibility drag current application URL without focus or automatic grants")
    }
}
