import AppKit
import IToolsCore

enum RegionCaptureSmokeChecks {
    static func wheel(in window: NSWindow, at point: CGPoint, units: CGScrollEventUnit = .pixel,
                      y: Int32 = -120, x: Int32 = 0, flags: CGEventFlags = [], momentum: Bool = false) -> NSEvent {
        let screenPoint = window.convertPoint(toScreen: point)
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                            wheel1: y, wheel2: x, wheel3: 0)!
        wheel.location = CGPoint(x: screenPoint.x, y: NSScreen.screens[0].frame.maxY - screenPoint.y)
        wheel.flags = flags
        if momentum { wheel.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 1) }
        return NSEvent(cgEvent: wheel)!
    }

    static func syntheticImage(width: Int, height: Int) throws -> CGImage {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { throw UserFacingError("Smoke: region fixture allocation failed") }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
        NSColor(calibratedWhite: 0.94, alpha: 1).setFill(); CGRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor(calibratedWhite: 0.98, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: 80, y: 80, width: width-160, height: height-160), xRadius: 20, yRadius: 20).fill()
        let title = "区域截图 · 原位编辑" as NSString
        title.draw(at: CGPoint(x: 130, y: height-170), withAttributes: [.font: NSFont.systemFont(ofSize: 40, weight: .semibold), .foregroundColor: NSColor.labelColor])
        for row in 0..<8 {
            let y = CGFloat(height-260-row*95)
            guard y > 100 else { continue }
            NSColor(calibratedWhite: row % 2 == 0 ? 0.87 : 0.91, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: 130, y: y, width: CGFloat(width-260), height: 65), xRadius: 9, yRadius: 9).fill()
            ("内容 \(row+1)   Select · Resize · Annotate" as NSString).draw(at: CGPoint(x: 150, y: y+18),
                withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.darkGray])
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = rep.cgImage else { throw UserFacingError("Smoke: region fixture encoding failed") }
        return image
    }
    static func checkTemporaryPin(_ result: AnnotationDocument, disposition: CaptureDisposition, frames: Int? = nil, exportURL: URL? = nil) throws {
        let service = CaptureService()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("保留这条消息", forType: .string)
        let changeCount = board.changeCount, recent = service.recent, previous = service.document
        let history = Storage.url("clipboard.json")
        let priorHistory = try? Data(contentsOf: history)
        func files() -> [String]? { try? FileManager.default.contentsOfDirectory(atPath: service.folder.path).sorted() }
        let before = files()
        try service.acceptRegionCapture(result, scrollingFrames: frames, disposition: disposition, pasteboard: board,
                                        sourceFrame: CGRect(x: 60, y: 60, width: 160, height: 120))
        guard let pin = service.pins.first, service.pins.count == 1, pin.isVisible, pin.temporary,
              pin.image.png == result.render()?.png, service.resultPanel == nil else {
            throw UserFacingError("Smoke: temporary capture did not produce one isolated annotated pin")
        }
        if let exportURL {
            let original = pin.image
            pin.sendEvent(wheel(in: pin, at: .zero, units: .line, y: -2))
            guard let picture = pin.contentView, picture.bounds.width < original.size.width,
                  let menu = picture.menu, let edit = menu.item(withTitle: "编辑"), let action = edit.action,
                  NSApp.sendAction(action, to: pin, from: edit),
                  let editor = pin.contentView as? ScrollingAnnotationWorkspace else {
                throw UserFacingError("Smoke: temporary pin missing context menu or editor")
            }
            editor.canvas.document.add(.init(tool: .redact, points: [.init(x: 30, y: 220), .init(x: 110, y: 280)], color: .black, width: 2))
            editor.canvas.document.add(.init(tool: .arrow, points: [.init(x: 800, y: 250), .init(x: 950, y: 250)], color: .red, width: 8))
            pin.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: pin.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
            guard pin.image.png != original.png, pin.isVisible, pin.temporary else {
                throw UserFacingError("Smoke: editing a temporary pin lost the image or privacy choice")
            }
            guard let save = pin.contentView?.menu?.item(withTitle: "另存为 PNG…"), let saveAction = save.action else {
                throw UserFacingError("Smoke: missing pin export command")
            }
            var prompts = 0
            pin.choosePNGDestination = { prompts += 1; return prompts == 1 ? nil : exportURL }
            guard NSApp.sendAction(saveAction, to: save.target, from: save), prompts == 1,
                  !FileManager.default.fileExists(atPath: exportURL.path), board.changeCount == changeCount else {
                throw UserFacingError("Smoke: cancelling pin export wrote a file or changed the pasteboard")
            }
            guard NSApp.sendAction(saveAction, to: save.target, from: save), prompts == 2,
                  let saved = try? Data(contentsOf: exportURL), saved == pin.image.png, pin.isVisible, pin.temporary,
                  let pixels = NSBitmapImageRep(data: saved), pixels.pixelsWide == 1000, pixels.pixelsHigh == 500,
                  let mask = pixels.colorAt(x: 70, y: 250)?.usingColorSpace(.deviceRGB),
                  mask.redComponent < 0.05, mask.greenComponent < 0.05, mask.blueComponent < 0.05, mask.alphaComponent == 1,
                  let arrow = pixels.colorAt(x: 850, y: 250)?.usingColorSpace(.deviceRGB),
                  arrow.alphaComponent == 1, arrow.redComponent > 0.9, arrow.greenComponent < 0.25, arrow.blueComponent < 0.25 else {
                throw UserFacingError("Smoke: saved pin lost the original pixels, mask or arrow")
            }
            print("PASS: zoomed temporary pin exports an annotated 1000×500 PNG with an opaque mask after cancelling once")
        }
        pin.close()
        guard service.pins.isEmpty, service.document === previous, service.recent == recent, files() == before,
              board.changeCount == changeCount, board.string(forType: .string) == "保留这条消息",
              (try? Data(contentsOf: history)) == priorHistory else {
            throw UserFacingError("Smoke: temporary pin changed editor, files, clipboard or history")
        }
    }

    static func run(destination: URL) throws {
        let displays = [
            CaptureDisplayGeometry(id: 11, frame: CGRect(x: 0, y: 0, width: 800, height: 600), scale: 2),
            CaptureDisplayGeometry(id: 22, frame: CGRect(x: -900, y: 80, width: 900, height: 700), scale: 1),
            CaptureDisplayGeometry(id: 33, frame: CGRect(x: 50, y: 600, width: 800, height: 600), scale: 2)
        ]
        let images = try displays.map { try syntheticImage(width: Int($0.frame.width*$0.scale), height: Int($0.frame.height*$0.scale)) }
        let windows = RegionCaptureController.makeWindows(displays: displays, snapshots: images)
        defer { windows.forEach { $0.close() } }
        guard windows.count == 3 else { throw UserFacingError("Smoke: region screenshot does not cover every display") }
        for (index, window) in windows.enumerated() {
            guard window.frame == displays[index].frame, !window.isVisible, window.canBecomeKey,
                  window.sharingType == .none, window.level == .screenSaver,
                  window.contentView is RegionCaptureWorkspace else { throw UserFacingError("Smoke: region workspace loses multi-display isolation") }
        }
        let window = windows[0], view = window.contentView as! RegionCaptureWorkspace
        var completed = false, cancelled = false
        view.onComplete = { _ in completed = true }; view.onCancel = { cancelled = true }
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
        }
        func space(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = [], repeating: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
                             windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                             isARepeat: repeating, keyCode: 49)!
        }
        func preview(_ name: String, appearance: NSAppearance.Name = .aqua) throws {
            window.appearance = NSAppearance(named: appearance); view.refreshSelection(); view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw UserFacingError("Smoke: region preview allocation failed") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent(name + ".png"))
        }
        let external = windows[1].contentView as! RegionCaptureWorkspace
        external.windowCandidates = [CGRect(x: 20, y: 100, width: 400, height: 240), CGRect(x: 0, y: 0, width: 800, height: 600)]
        let background = CGRect(x: 5, y: 20, width: 760, height: 550)
        let foreground = CGRect(x: 50, y: 110, width: 340, height: 200)
        let overlap = CGPoint(x: 220, y: 220)
        guard external.controlCandidate(background, at: CGPoint(x: 560, y: 220)) == background,
              external.controlCandidate(background, at: overlap) == nil,
              external.controlCandidate(foreground, at: overlap) == foreground else {
            throw UserFacingError("Smoke: background hover target leaked into the front window")
        }
        print("PASS: moving over a foreground window discards a stale background control before the next AX result")
        external.windowPickMode = true
        let externalClick = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 220, y: 220), modifierFlags: [], timestamp: 0,
                                              windowNumber: windows[1].windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        external.mouseDown(with: externalClick)
        guard external.document.captureRegion == CGRect(x: 20, y: 100, width: 400, height: 240),
              !external.windowPickMode else { throw UserFacingError("Smoke: window picking loses topmost order or extended-display coordinates") }
        external.document.undo(); external.refreshSelection(); external.isActive = false
        guard external.selection == nil else { throw UserFacingError("Smoke: window selection cannot be undone") }
        print("PASS: window mode selects the topmost frozen candidate on an external display; selection remains adjustable and undoable")
        try preview("region-before-selection")
        guard view.handleCaptureShortcut(space(.keyDown)), view.windowPickMode, !view.spaceToMove,
              view.handleCaptureShortcut(space(.keyDown)), !view.windowPickMode else {
            throw UserFacingError("Smoke: Space before selection no longer toggles window picking")
        }
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 600, y: 450)))
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 100, y: 200)))
        guard view.scrollPrompt == nil else { throw UserFacingError("Smoke: scroll prompt covered an unfinished selection") }
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 100, y: 200)))
        let initial = CGRect(x: 200, y: 400, width: 1000, height: 500)
        guard view.document.captureRegion == initial, !completed, view.acceptsFirstMouse(for: nil), !view.canvas.isHidden else {
            throw UserFacingError("Smoke: releasing a region finishes capture rather than allowing adjustment")
        }
        print("PASS: frozen screenshot workspaces cover three displays; reverse selection leaves mask, canvas and toolbar open without completing")
        let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: "\t",
                                   charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
        let center = CGPoint(x: 350, y: 325)
        guard let prompt = view.scrollPrompt, prompt.frame.midX == center.x, prompt.frame.midY == center.y,
              view.hitTest(center) === view.canvas else {
            throw UserFacingError("Smoke: scroll prompt is off center or intercepts the canvas")
        }
        var handoff: (CGDirectDisplayID, CGRect, CGFloat)?
        view.onScroll = { id, pixels, _, disposition, event in
            if let event, let wheel = NSEvent(cgEvent: event), disposition == .saveAndCopy { handoff = (id, pixels, wheel.scrollingDeltaY) }
        }
        guard !view.handleCaptureShortcut(tab), view.document.captureRegion == initial else {
            throw UserFacingError("Smoke: Tab still toggled capture modes")
        }
        try preview("region-scroll-tab")
        let localSelection = view.selection!
        let localToolbar = RegionCaptureWorkspace.toolbarFrame(selection: localSelection, bounds: view.bounds)
        for display in displays {
            let globalSelection = localSelection.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
            let globalToolbar = RegionCaptureWorkspace.toolbarFrame(selection: globalSelection, bounds: display.frame)
            guard globalToolbar == localToolbar.offsetBy(dx: display.frame.minX, dy: display.frame.minY) else {
                throw UserFacingError("Smoke: capture toolbar moved when starting on an extended display")
            }
        }
        print("PASS: unified capture toolbar retains the selected position across multiple displays")
        for width: CGFloat in [80, 120, 175, 176, 240] {
            for x in [0, (view.bounds.width-width)/2, view.bounds.width-width] {
                let rect = CGRect(x: x, y: 200, width: width, height: 150)
                let bar = RegionCaptureWorkspace.toolbarFrame(selection: rect, bounds: view.bounds)
                view.document.captureRegion = CGRect(x: x * 2, y: 400, width: width * 2, height: 300)
                view.refreshSelection()
                guard view.bounds.contains(bar), !bar.intersects(rect), let hint = view.scrollPrompt?.frame,
                      rect.contains(hint), hint.midX == rect.midX, hint.midY == rect.midY else {
                    throw UserFacingError("Smoke: toolbar or centered prompt misplaced in a narrow selection")
                }
            }
        }
        view.document.tool = .arrow
        view.refreshSelection()
        guard view.scrollPrompt == nil else { throw UserFacingError("Smoke: scroll prompt covered annotations") }
        view.document.tool = .select
        print("PASS: scroll prompt centered in normal and narrow selections, passes through pointer events and hides during annotation")
        // A toolbar can sit inside a very tall selection. Scrolling over it must not scroll the source.
        view.document.captureRegion = CGRect(origin: .zero, size: view.document.image!.size)
        view.refreshSelection()
        let inside = RegionCaptureWorkspace.toolbarFrame(selection: view.selection!, bounds: view.bounds)
        view.scrollWheel(with: wheel(in: window, at: CGPoint(x: inside.midX, y: inside.midY)))
        view.document.captureRegion = initial
        view.refreshSelection()
        view.scrollWheel(with: wheel(in: window, at: .zero))
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: 0, x: -120))
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: -10, x: 120))
        for flags in [CGEventFlags.maskCommand, .maskControl, .maskAlternate, .maskShift] {
            view.canvas.scrollWheel(with: wheel(in: window, at: center, flags: flags))
        }
        let inertial = wheel(in: window, at: center, momentum: true)
        view.canvas.scrollWheel(with: inertial)
        guard !inertial.momentumPhase.isEmpty, handoff == nil else {
            throw UserFacingError("Smoke: toolbar, outside, horizontal, modified or momentum wheel started capture")
        }
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: -1))
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: 1))
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: -5))
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: -6))
        guard handoff == nil else { throw UserFacingError("Smoke: trackpad jitter or a reversed gesture started capture") }
        view.canvas.scrollWheel(with: wheel(in: window, at: center, y: -1))
        guard handoff?.1 == initial, handoff?.2 == -12, view.scrollPrompt == nil else {
            throw UserFacingError("Smoke: precise wheel lost accumulated motion at the 12-point threshold")
        }
        handoff = nil
        for units in [CGScrollEventUnit.line, .pixel] {
            let step: Int32 = units == .line ? 1 : 120
            view.canvas.scrollWheel(with: wheel(in: window, at: center, units: units, y: step))
            guard handoff == nil else { throw UserFacingError("Smoke: upward scroll started capture") }
            let down = wheel(in: window, at: center, units: units, y: -step)
            view.canvas.scrollWheel(with: down)
            guard handoff?.0 == displays[0].id, handoff?.1 == initial, handoff?.2 == down.scrollingDeltaY else {
                throw UserFacingError("Smoke: scrolling down changed the first wheel event or selection")
            }
            handoff = nil
        }
        let ocrWindow = RegionCaptureController.makeWindows(displays: [displays[0]], snapshots: [images[0]], allowScrolling: false)[0]
        defer { ocrWindow.close() }
        let ocr = ocrWindow.contentView as! RegionCaptureWorkspace
        ocr.document.captureRegion = initial
        ocr.refreshSelection()
        ocr.onScroll = view.onScroll
        ocr.canvas.scrollWheel(with: wheel(in: ocrWindow, at: center))
        guard !ocr.handleCaptureShortcut(tab), handoff == nil, ocr.scrollPrompt == nil else { throw UserFacingError("Smoke: OCR offered scrolling capture") }
        print("PASS: wheel starts capture without Tab, preserves the first tick or accumulated 12-point gesture, skips jitter, momentum, modifiers, toolbar, horizontal motion and OCR")

        func arrow(_ key: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                             isARepeat: false, keyCode: key)!
        }
        guard view.handleCaptureShortcut(arrow(124)), view.document.captureRegion == initial.offsetBy(dx: 1, dy: 0),
              view.handleCaptureShortcut(arrow(126, .command)), view.document.captureRegion?.maxY == initial.maxY + 1,
              view.handleCaptureShortcut(arrow(123, .shift)), view.document.captureRegion?.minX == initial.minX + 2,
              view.document.captureRegion?.maxX == initial.maxX + 1 else {
            throw UserFacingError("Smoke: selection nudge or resize didn't use native pixels")
        }
        for _ in 0..<3 { view.document.undo() }
        view.refreshSelection()
        guard view.document.captureRegion == initial else { throw UserFacingError("Smoke: nudge undo changed original selection") }
        print("PASS: unified selection nudges and expands/shrinks individual edges by one Retina pixel, with undo")

        view.canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 350, y: 320)))
        view.canvas.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 390, y: 350)))
        view.canvas.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 390, y: 350)))
        guard view.document.captureRegion == initial.offsetBy(dx: 80, dy: 60) else { throw UserFacingError("Smoke: empty selection cannot be dragged directly") }
        view.document.undo(); view.refreshSelection()
        guard view.document.captureRegion == initial else { throw UserFacingError("Smoke: selection move undo failed") }
        let handles: [(CGPoint, CGPoint)] = [
            (.init(x:100,y:200), .init(x:80,y:180)), (.init(x:350,y:200), .init(x:350,y:180)),
            (.init(x:600,y:200), .init(x:620,y:180)), (.init(x:600,y:325), .init(x:620,y:325)),
            (.init(x:600,y:450), .init(x:620,y:470)), (.init(x:350,y:450), .init(x:350,y:470)),
            (.init(x:100,y:450), .init(x:80,y:470)), (.init(x:100,y:325), .init(x:80,y:325))
        ]
        for (start, end) in handles {
            guard view.hitTest(start) === view else { throw UserFacingError("Smoke: annotation canvas intercepts selection resize handles") }
            view.mouseDown(with: mouse(.leftMouseDown, start)); view.mouseDragged(with: mouse(.leftMouseDragged, end))
            view.mouseUp(with: mouse(.leftMouseUp, end))
            guard let region = view.document.captureRegion, region.width > initial.width || region.height > initial.height else {
                throw UserFacingError("Smoke: one of the eight selection handles cannot resize")
            }
            view.document.undo(); view.refreshSelection()
            guard view.document.captureRegion == initial else { throw UserFacingError("Smoke: resizing selection cannot be undone") }
        }
        view.document.tool = .arrow
        guard view.handleCaptureShortcut(space(.keyDown)), view.spaceToMove, !completed else {
            throw UserFacingError("Smoke: Space pinned before a possible drag")
        }
        view.canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 350, y: 320)))
        view.canvas.scrollWheel(with: wheel(in: window, at: center))
        guard handoff == nil else { throw UserFacingError("Smoke: panning the selection triggered scrolling capture") }
        view.canvas.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: -400, y: -200)))
        guard view.selection!.minX == 0, view.selection!.minY == 0,
              view.selection!.width == 500, view.selection!.height == 250 else { throw UserFacingError("Smoke: moving selection spills outside its display") }
        guard view.handleCaptureShortcut(space(.keyUp)), !view.spaceToMove, !completed else {
            throw UserFacingError("Smoke: Space drag also pinned the image")
        }
        view.document.undo(); view.refreshSelection()
        print("PASS: empty-area drag, eight resize handles, Space panning and display-edge clipping preserve native pixels; each adjustment is one undoable change")

        view.document.tool = .arrow
        view.canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 220, y: 270)))
        view.canvas.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 370, y: 340)))
        view.canvas.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 370, y: 340)))
        guard view.document.marks.count == 1, hypot(view.document.marks[0].points[0].x-440, view.document.marks[0].points[0].y-540) < 0.01 else {
            throw UserFacingError("Smoke: annotations use cropped coordinates instead of frozen-screen pixels; points=\(view.document.marks.map(\.points)) frame=\(view.canvas.frame) imageRect=\(view.canvas.imageRect) size=\(view.document.image!.size)")
        }
        guard !view.handleCaptureShortcut(arrow(124)), view.document.captureRegion == initial else {
            throw UserFacingError("Smoke: selection consumed an arrow key meant for a selected mark")
        }
        view.document.tool = .text
        view.canvas.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 410, y: 400)))
        guard let editor = view.canvas.subviews.compactMap({ $0 as? InlineAnnotationTextView }).first,
              window.firstResponder === editor else { throw UserFacingError("Smoke: overlay text requires a separate modal editor") }
        view.canvas.scrollWheel(with: wheel(in: window, at: center))
        guard handoff == nil, window.firstResponder === editor,
              !view.handleCaptureShortcut(space(.keyDown)), !view.handleCaptureShortcut(space(.keyUp)), !completed else {
            throw UserFacingError("Smoke: wheel or Space interfered with inline text")
        }
        editor.insertText("图片内编辑\nNative inline text", replacementRange: NSRange(location: 0, length: 0))
        window.makeFirstResponder(view.canvas)
        guard view.document.marks.count == 2, view.document.marks[1].text.hasPrefix("图片内编辑") else { throw UserFacingError("Smoke: overlay text did not commit on focus loss") }
        try preview("region-edit-light")
        try preview("region-edit-dark", appearance: .darkAqua)
        view.document.undo(); view.refreshSelection()
        guard view.document.marks.count == 1 else { throw UserFacingError("Smoke: overlay text edit does not share annotation undo history") }
        view.document.redo(); view.refreshSelection()
        let regionBefore = view.document.captureRegion
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 650, y: 490)))
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 750, y: 550)))
        guard view.selection == CGRect(x: 650, y: 490, width: 100, height: 60) else {
            throw UserFacingError("Smoke: dragging outside the selection should draw a replacement")
        }
        view.canvas.scrollWheel(with: wheel(in: window, at: CGPoint(x: 700, y: 520)))
        guard handoff == nil else { throw UserFacingError("Smoke: undersized selection started scrolling capture") }
        view.document.undo(); view.refreshSelection()
        guard view.document.captureRegion == regionBefore, view.document.marks.count == 2 else { throw UserFacingError("Smoke: undo reselect loses annotations") }
        print("PASS: clipped overlay canvas uses full-resolution coordinates; native multiline text edits in place; annotation and selection undo share history without flattening")

        let textBounds = view.document.marks[1].bounds
        let textPoint = CGPoint(x: textBounds.midX/2, y: textBounds.midY/2)
        view.canvas.mouseDown(with: mouse(.leftMouseDown, textPoint, clicks: 2))
        guard let composed = view.canvas.subviews.compactMap({ $0 as? InlineAnnotationTextView }).first else {
            throw UserFacingError("Smoke: cannot reopen overlay text for input-method composition")
        }
        composed.setMarkedText("图片内编辑", selectedRange: NSRange(location: 0, length: 0),
                               replacementRange: NSRange(location: 0, length: composed.string.utf16.count))
        guard let result = view.selectedDocument(), let rendered = result.render(), let data = rendered.png,
              rendered.size == NSSize(width: 1000, height: 500), result.marks.count == 2,
              result.marks[1].text == "图片内编辑", view.document.editingTextID == nil,
              hypot(result.marks[0].points[0].x-240, result.marks[0].points[0].y-140) < 0.01 else { throw UserFacingError("Smoke: final screenshot loses crop resolution or editable object positions") }
        let expected = images[0].cropping(to: CGRect(x: initial.minX, y: CGFloat(images[0].height)-initial.maxY, width: initial.width, height: initial.height))!
        let source = NSBitmapImageRep(cgImage: expected), actual = NSBitmapImageRep(data: data)!
        for p in [CGPoint(x:20,y:20), CGPoint(x:950,y:450), CGPoint(x:20,y:450)] {
            let a = source.colorAt(x: Int(p.x), y: Int(p.y))!.usingColorSpace(.deviceRGB)!
            let b = actual.colorAt(x: Int(p.x), y: Int(p.y))!.usingColorSpace(.deviceRGB)!
            guard abs(a.redComponent-b.redComponent) < 0.02, abs(a.greenComponent-b.greenComponent) < 0.02 else {
                throw UserFacingError("Smoke: mask or toolbar leaked into the saved screenshot")
            }
        }
        try data.write(to: destination.appendingPathComponent("region-final.png"))
        let isolated = NSPasteboard.withUniqueName(); defer { isolated.releaseGlobally() }
        let service = CaptureService()
        let origin = CGRect(x: 60, y: 100, width: 500, height: 250)
        try service.acceptRegionCapture(result, pasteboard: isolated, sourceFrame: origin)
        guard isolated.data(forType: .png) == data, service.document === result, service.document.marks.count == 2, !service.recent.isEmpty else {
            throw UserFacingError("Smoke: region completion does not save/copy the final annotations or preserve editable objects")
        }
        print("PASS: final crop saves/copies annotated native PNG to an isolated pasteboard; mask, border and toolbar are excluded; editable objects survive completion")
        guard let card = service.resultPanel, card.isVisible, !card.canBecomeKey, let file = service.recent.first,
              let edit = card.contentView?.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.title == "补标注" }) else {
            throw UserFacingError("Smoke: capture result card or edit action missing")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.27))
        if let cardView = card.contentView, let rep = cardView.bitmapImageRepForCachingDisplay(in: cardView.bounds) {
            cardView.cacheDisplay(in: cardView.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: destination.appendingPathComponent("result-card.png"))
        }
        edit.performClick(nil)
        guard let editor = service.resultEditors.first, let workspace = editor.contentView as? ScrollingAnnotationWorkspace,
              workspace.canvas.document.marks == result.marks, !card.isVisible, service.resultPanel == nil else {
            throw UserFacingError("Smoke: original editable marks did not open in the result editor")
        }
        workspace.canvas.document.add(Annotation(tool: .ellipse, points: [.init(x: 30,y: 30), .init(x: 90,y: 90)], color: .systemPink, width: 5))
        editor.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: editor.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        guard let revised = service.resultPanel, service.resultEditors.isEmpty, service.document.marks.count == 3,
              result.marks.count == 2, try Data(contentsOf: file) == data, let copy = isolated.data(forType: .png),
              copy != data, let saved = service.recent.first, try Data(contentsOf: saved) == copy else {
            throw UserFacingError("Smoke: result edits must update the pasteboard and save a separate copy")
        }
        revised.performPrimary(); revised.performPrimary()
        guard service.resultPanel == nil, !revised.isVisible, service.pins.count == 1,
              service.pins.first?.image.png == copy else { throw UserFacingError("Smoke: edited result did not pin exactly once") }
        service.pins.first?.close()
        try service.acceptRegionCapture(result, disposition: .pin, pasteboard: isolated, sourceFrame: origin)
        guard service.resultPanel == nil, service.pins.count == 1, service.pins.first?.temporary == false,
              isolated.data(forType: .png) == data else { throw UserFacingError("Smoke: direct pin lost its copy or opened a second result") }
        service.pins.first?.close()
        print("PASS: result card → independent editable marks → Return saves a copy → one pin, direct pin skips the card")
        try checkTemporaryPin(result, disposition: .temporaryPin, exportURL: destination.appendingPathComponent("pin-\(UUID()).png"))
        print("PASS: temporary region pin keeps original clipboard, history, recent files and main editor unchanged")
        let pinKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, characters: "t", charactersIgnoringModifiers: "t",
                                      isARepeat: false, keyCode: 17)!
        var requested: [CaptureDisposition] = []
        view.onComplete = { requested.append($0) }
        view.pinSelection(as: .temporaryPin)
        guard requested == [.temporaryPin] else { throw UserFacingError("Smoke: temporary pin shortcut requested a saved region") }
        guard view.handleCaptureShortcut(pinKey), requested == [.temporaryPin, .pin], !ocr.handleCaptureShortcut(pinKey) else {
            throw UserFacingError("Smoke: region pin shortcut lost its destination or intercepted OCR")
        }
        requested.removeAll()
        window.makeFirstResponder(view.canvas)
        guard !view.handleCaptureShortcut(space(.keyDown, .command)), !view.handleCaptureShortcut(space(.keyUp)),
              view.handleCaptureShortcut(space(.keyDown)), view.handleCaptureShortcut(space(.keyDown, repeating: true)),
              view.handleCaptureShortcut(space(.keyUp)), requested.isEmpty, view.handleCaptureShortcut(space(.keyDown)), requested.isEmpty,
              view.handleCaptureShortcut(space(.keyUp)), requested == [.pin], !view.handleCaptureShortcut(space(.keyUp)) else {
            throw UserFacingError("Smoke: only an unmodified Space tap should pin the region once")
        }
        view.keyDown(with: arrow(36))
        guard requested == [.pin, .saveAndCopy], handoff == nil else {
            throw UserFacingError("Smoke: region actions unexpectedly started a long capture")
        }
        print("PASS: Space picks windows before selection, pans without pinning and pins on release; ⌘T, temporary pin and Return complete directly")
        var initialLongDocument: AnnotationDocument?
        view.onScroll = { _, _, document, disposition, event in
            if disposition == .saveAndCopy, event != nil { initialLongDocument = document }
        }
        view.canvas.scrollWheel(with: wheel(in: window, at: center))
        guard let initialLongDocument, initialLongDocument.marks == result.marks, initialLongDocument.image?.size == result.image?.size,
              initialLongDocument.tool == result.tool, initialLongDocument.canUndo else {
            throw UserFacingError("Smoke: automatic scrolling dropped the first viewport's annotations or undo history")
        }
        initialLongDocument.undo()
        guard initialLongDocument.marks != result.marks, view.document.marks.count == 2,
              view.document.captureRegion == initial, initialLongDocument.image?.size == result.image?.size else {
            throw UserFacingError("Smoke: undo after scrolling changed the frozen region or restored uncropped pixels")
        }
        initialLongDocument.redo()
        guard initialLongDocument.marks == result.marks else { throw UserFacingError("Smoke: lost redo after scrolling") }
        print("PASS: scrolling inherits cropped native coordinates, text, drawing tool and independent undo/redo")
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                           charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        guard cancelled, !completed, windows.allSatisfy({ !$0.isVisible }) else { throw UserFacingError("Smoke: cancel loses workspace isolation") }
        print("PASS: Esc cancels the workspace; checks never show display windows, capture the desktop or write the general pasteboard")
    }
}
