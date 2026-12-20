import AppKit
import SwiftUI
import IToolsCore

enum CaptureTextSmokeChecks {
    static func checkEditorRecognition(image: NSImage) throws {
        let service = CaptureService()
        let document = AnnotationDocument(image: image)
        service.document = document
        defer { service.recognitionPanel?.close() }
        func wait() throws {
            let deadline = Date().addingTimeInterval(60)
            while service.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            guard !service.busy else { throw UserFacingError("Smoke: editor OCR timed out") }
        }
        let mask = Annotation(tool: .redact, points: [.init(x: 15, y: 220), .init(x: 600, y: 315)], color: .black, width: 4)
        let overlay = CaptureTextOverlay(frame: .zero)
        overlay.pasteboard = .withUniqueName()
        defer { overlay.pasteboard.releaseGlobally() }
        let buttons = CaptureTextButtons(overlay: overlay, editor: service)
        buttons.show(translate: false)
        try wait()
        let revision = service.editorRevision
        document.tool = .redact
        guard service.recognizedText.localizedCaseInsensitiveContains("Intel"), service.recognitionBoxes.count >= 2,
              let panel = service.recognitionPanel, panel.isVisible,
              let apply = (panel.contentView as? NSHostingView<CaptureTextResult>)?.rootView.applyCorrection else {
            throw UserFacingError("Smoke: editor OCR or its panel lost the original line")
        }
        let previous = service.recognizedText
        document.add(mask)
        guard !apply(previous, "old text") else { throw UserFacingError("Smoke: review survived a redaction") }
        service.editRecognizedText("stale editor callback", revision: revision)
        service.showRecognitionResult(translate: true)
        guard service.recognitionOutdated, service.recognizedText.isEmpty, service.recognitionBoxes.isEmpty, service.previousTextDraft == nil,
              !panel.isVisible, service.recognitionPanel == nil else {
            throw UserFacingError("Smoke: redaction retained stale OCR or reopened an old translation")
        }
        buttons.show(translate: true)
        try wait()
        guard let translation = service.recognitionPanel?.contentView as? NSHostingView<CaptureTextResult>,
              translation.rootView.applyCorrection != nil else {
            throw UserFacingError("Smoke: first whole-image translation missing correction action")
        }
        print("PASS: editor toolbar first extraction and fresh whole-image translation both offer revision-checked correction")
        guard !service.recognitionOutdated, !service.recognizedText.localizedCaseInsensitiveContains("Intel"),
              service.recognizedText.localizedCaseInsensitiveContains("Monterey") else {
            throw UserFacingError("Smoke: OCR did not read the redacted pixels")
        }
        document.undo()
        guard service.recognizedText.isEmpty else { throw UserFacingError("Smoke: undo retained OCR") }
        service.recognize(presentResult: true)
        document.redo() // Change the pixels before the main queue receives the result.
        try wait()
        guard service.recognitionOutdated, service.recognizedText.isEmpty, service.recognitionPanel == nil else {
            throw UserFacingError("Smoke: late OCR overwrote a redaction")
        }
        service.recognize()
        try wait()
        service.editRecognizedText("manual correction", revision: service.editorRevision)
        document.crop(to: CGRect(x: 0, y: 0, width: 300, height: 130))
        guard service.recognizedText.isEmpty, service.previousTextDraft == "manual correction" else {
            throw UserFacingError("Smoke: crop retained active OCR or lost an edited draft")
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("保留备注", forType: .string)
        let count = board.changeCount, recent = service.recent
        let blank = AnnotationDocument(image: image)
        blank.add(.init(tool: .redact, points: [.zero, .init(x: 640, y: 340)], color: .black, width: 4))
        for sample in [blank, AnnotationDocument(image: image)] {
            try service.acceptRegionCapture(sample, disposition: .recognitionOnly, pasteboard: board)
            try wait()
            service.refreshRecent()
            guard service.document === document, service.recent == recent, board.changeCount == count,
                  board.string(forType: .string) == "保留备注" else {
                throw UserFacingError("Smoke: recognize-only changed editor, files or clipboard")
            }
        }
        print("PASS: text and blank recognize-only captures preserve editor, recent images and clipboard")
        document.undo()
        try wait()
        guard service.recognitionPanel?.isVisible == true, service.recognizedText.isEmpty,
              let independent = service.recognitionPanel?.contentView as? NSHostingView<CaptureTextResult>,
              independent.rootView.applyCorrection == nil, service.previousTextDraft == "manual correction" else {
            throw UserFacingError("Smoke: separate screen OCR replaced an unsaved editor draft")
        }
        print("PASS: editor OCR invalidates on redaction, crop, undo/redo and late callbacks; revised pixels, drafts and independent screen OCR verified")
    }

    private static func checkPinPlacement() throws {
        let screen = CGRect(x: -1400, y: -90, width: 1400, height: 900)
        let initial = CGRect(x: -900, y: 240, width: 400, height: 220)
        let otherDisplay = initial.offsetBy(dx: 1400, dy: 0)
        let corner = CGRect(x: screen.maxX - initial.width, y: screen.minY, width: initial.width, height: initial.height)
        func place(_ frames: [CGRect], _ size: CGRect = initial) -> CGRect {
            PinnedImagePanel.placement(for: size, within: screen, alongside: frames, titleHeight: 20)
        }
        let topLeft = CGRect(x: screen.minX, y: screen.maxY - initial.height, width: initial.width, height: initial.height)
        let next = place([topLeft], topLeft)
        let widePin = CGRect(x: topLeft.minX, y: topLeft.minY, width: 800, height: topLeft.height)
        guard next == topLeft.offsetBy(dx: topLeft.width + 12, dy: 0),
              place([next, otherDisplay], topLeft) == topLeft,
              place([widePin], widePin) == widePin.offsetBy(dx: 0, dy: -widePin.height - 12) else {
            throw UserFacingError("Smoke: top-left pin row, wrap or slot reuse failed")
        }
        let second = place([initial])
        let third = place([initial, second, otherDisplay])
        let fourth = place([initial, second, third])
        let edge = place([initial, second, corner])
        let large = CGRect(x: -1050, y: 40, width: 700, height: 720)
        let fitted = place([large], large)
        guard place([otherDisplay]) == initial, second.size == initial.size, third.size == initial.size,
              second.minX > initial.maxX, third.maxX < initial.minX,
              fourth == third.offsetBy(dx: 28, dy: -28), screen.contains(edge), edge != corner,
              place([initial, third]) == second, screen.contains(fitted), fitted.intersection(large).isEmpty,
              fitted.width < large.width, fitted.width == fitted.height - 20,
              screen.contains(place([screen])) else {
            throw UserFacingError("Smoke: pin spacing, scaling, slot reuse or fourth-window cascade failed")
        }
        print("PASS: three pins use separate spaces, a fourth cascades, large pins fit and closed slots are reusable per screen")
        func result(_ pin: CGRect) -> CGRect {
            CaptureRecognitionPanel.resultFrame(beside: pin, size: CGSize(width: 460, height: 340), visible: screen)
        }
        let centered = CGRect(x: -900, y: 225, width: 400, height: 300)
        let narrow = centered.offsetBy(dx: 120, dy: -300)
        let nearRight = centered.offsetBy(dx: 450, dy: 260)
        let wide = CGRect(x: -1300, y: 320, width: 1200, height: 350)
        let crowded = screen.insetBy(dx: 40, dy: 40).offsetBy(dx: -20, dy: 0)
        guard result(centered).minX > centered.maxX, result(centered).maxY == centered.maxY,
              result(narrow).minX >= narrow.maxX, result(narrow).width >= CaptureTextResult.minimumWidth,
              result(nearRight).maxX < nearRight.minX, result(wide).maxY < wide.minY,
              result(crowded).maxX == screen.maxX,
              [centered, narrow, nearRight, wide, crowded].allSatisfy({ screen.contains(result($0)) }) else {
            throw UserFacingError("Smoke: pin text panel lost right-side priority, overlap avoidance or display bounds")
        }
    }

    private static func checkReview(image: NSImage) throws {
        let board = NSPasteboard.withUniqueName()
        let panel = FloatingToolPanel(title: "核对测试")
        defer { panel.close(); board.releaseGlobally() }
        let sample = "Sources/IT001s/O0l1.swift\n-10.25%"
        let boxes = [CGRect(x: 0.05, y: 0.68, width: 0.52, height: 0.11), CGRect(x: 0.08, y: 0.14, width: 0.41, height: 0.14)]
        let overlay = CaptureTextOverlay()
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let line = CaptureTextResult.previewLine(boxes[0], in: source),
              line.width < source.width, line.height < source.height else {
            throw UserFacingError("Smoke: missing the original OCR line preview")
        }
        let result = CaptureTextResult(text: sample, translate: false, pasteboard: board, closeAfterCopy: true,
                                       boxes: boxes, source: source, highlight: overlay.review) {}
        CaptureRecognitionPanel.setResult(result, in: panel)
        panel.makeKeyAndOrderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        guard let root = panel.contentView,
              let editor = descendants(root).compactMap({ $0 as? NSTextView }).first(where: { $0.isEditable }),
              editor.string == sample, let layout = editor.layoutManager,
              layout.temporaryAttribute(.underlineStyle, atCharacterIndex: 10, effectiveRange: nil) != nil else {
            throw UserFacingError("Smoke: OCR changed a value or lost its review markers")
        }
        panel.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (sample as NSString).length - 1, length: 0))
        guard overlay.reviewBox == boxes[1] else { throw UserFacingError("Smoke: OCR review highlighted the wrong source row") }
        editor.setSelectedRange((sample as NSString).range(of: "IT001s"))
        editor.insertText("ITools", replacementRange: editor.selectedRange())
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        let expected = "Sources/ITools/O0l1.swift\n-10.25%"
        guard overlay.reviewBox == boxes[0], editor.string == expected,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                           windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36), panel.performKeyEquivalent(with: event),
              board.string(forType: .string) == expected else {
            throw UserFacingError("Smoke: corrected OCR value could not be copied without changing other digits")
        }
        editor.insertText("\n", replacementRange: NSRange(location: 0, length: 0))
        guard overlay.reviewBox == nil else { throw UserFacingError("Smoke: multiline OCR edit kept an invalid source location") }
        print("PASS: OCR line preview, ambiguous O/0 l/1, paths, signs, percentages and exact edited copy on a private pasteboard")
    }

    private static func checkCorrectionsAndCodes() throws {
        let link = "https://example.com/private-invite"
        let qr = try QRCodeRenderer.image(text: link)
        let page = NSImage(size: NSSize(width: 680, height: 3300))
        page.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: page.size).fill()
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 40, weight: .medium), .foregroundColor: NSColor.black]
        ("Monterey handbook" as NSString).draw(at: CGPoint(x: 40, y: 3150), withAttributes: style)
        qr.draw(at: CGPoint(x: 160, y: 440), from: .zero, operation: .copy, fraction: 1)
        ("Intel reference" as NSString).draw(at: CGPoint(x: 40, y: 100), withAttributes: style)
        page.unlockFocus()

        let service = CaptureService(), board = NSPasteboard.withUniqueName()
        defer { service.recognitionPanel?.close(); board.releaseGlobally() }
        service.document = AnnotationDocument(image: page)
        service.recognize(presentResult: true, pasteboard: board)
        let deadline = Date().addingTimeInterval(60)
        while service.busy && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let body = service.recognizedText
        guard !service.busy, body.localizedCaseInsensitiveContains("Monterey"), body.localizedCaseInsensitiveContains("Intel"),
              !body.contains(link), service.recognizedCodes == [link],
              let panel = service.recognitionPanel, let host = panel.contentView as? NSHostingView<CaptureTextResult>,
              host.rootView.codes == [link] else {
            throw UserFacingError("Smoke: long OCR page failed to separate its two paragraphs and QR payload")
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        guard let editor = descendants(host).compactMap({ $0 as? NSTextView }).first(where: { $0.isEditable }) else {
            throw UserFacingError("Smoke: mixed QR and text panel lost the text editor")
        }
        editor.selectAll(nil)
        editor.insertText("unapplied", replacementRange: editor.selectedRange())
        panel.close()
        guard editor.string == "unapplied", service.recognizedText == body else {
            throw UserFacingError("Smoke: closing the result committed an unapplied correction")
        }

        let original = body + "\nReference O123", corrected = body + "\nReference 0123"
        service.editRecognizedText(original, revision: service.editorRevision)
        service.showRecognitionResult(pasteboard: board)
        guard let apply = (service.recognitionPanel?.contentView as? NSHostingView<CaptureTextResult>)?.rootView.applyCorrection,
              apply(original, corrected), service.recognizedText == corrected,
              CaptureTextResult.TranslationInput(service.recognizedText).content == corrected,
              !apply(original, "stale") else {
            throw UserFacingError("Smoke: wrong or stale correction reached the translation input")
        }
        service.showRecognitionResult(pasteboard: board)
        guard let reopened = service.recognitionPanel else { throw UserFacingError("Smoke: could not reopen a correction") }
        reopened.contentView?.layoutSubtreeIfNeeded()
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                           windowNumber: reopened.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                           isARepeat: false, keyCode: 36), reopened.performKeyEquivalent(with: event),
              board.string(forType: .string) == corrected else { throw UserFacingError("Smoke: default copy included QR or stale text") }

        let codeResults = CaptureCodeResults(text: service.recognizedText, codes: service.recognizedCodes) { value, _ in
            board.clearContents()
            board.setString(value, forType: .string)
        }
        codeResults.copyCodes(includingText: false)
        guard board.string(forType: .string) == link else { throw UserFacingError("Smoke: QR copy included private body text") }
        codeResults.copyCodes(includingText: true)
        guard board.string(forType: .string) == corrected + "\n\n" + link else { throw UserFacingError("Smoke: explicit combined copy failed") }

        service.document = AnnotationDocument(image: qr)
        service.editRecognizedText(corrected, revision: service.editorRevision)
        let qrOnly = CaptureRecognitionPanel.makePanel(text: "", codes: [link], pasteboard: board)
        defer { qrOnly.close() }
        guard service.recognizedCodes.isEmpty, !apply(corrected, "stale"),
              let codes = qrOnly.contentView as? NSHostingView<CaptureTextResult>,
              codes.rootView.codes == [link], codes.rootView.applyCorrection == nil else {
            throw UserFacingError("Smoke: changing images kept a prior review or QR-only result was missing")
        }
        print("PASS: O/0 applies explicitly, stale reviews rejected, long page QR payload excluded from copy and translation, QR-only and combined copy verified")
    }

    static func run(image: NSImage) throws {
        try checkCorrectionsAndCodes()
        try checkReview(image: image)
        try checkEditorRecognition(image: image)
        try checkPinPlacement()
        guard CaptureTextResult.source(for: "文字")?.hasPrefix("zh") == true, CaptureTextResult.source(for: "Copy") == "en" else {
            throw UserFacingError("Smoke: short Chinese or English selection has no explicit translation source")
        }
        for sample in ["本次尚未覆盖安装到 /AppLication", "本次尚未覆盖安装到 /Applications。",
                       "Sources/ITools/CaptureTextResult.swift\n\n本次尚未覆盖安装到 /AppLication"] {
            guard CaptureTextResult.source(for: sample)?.hasPrefix("zh") == true else {
                throw UserFacingError("Smoke: the path changed the detected language of the Chinese sentence")
            }
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let deadline = Date().addingTimeInterval(90)
        func wait(_ message: String, until ready: () -> Bool) throws {
            while !ready() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            guard ready() else { throw UserFacingError("Smoke: " + message) }
        }
        func checkResultPanel(_ overlay: CaptureTextOverlay, owner: NSWindow) throws {
            func checkEditor(_ panel: NSWindow) throws {
                func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
                panel.contentView?.layoutSubtreeIfNeeded()
                guard let root = panel.contentView,
                      let editor = descendants(root).compactMap({ $0 as? NSTextView }).first(where: { $0.isEditable }),
                      !editor.string.isEmpty, (root as? NSHostingView<CaptureTextResult>)?.rootView.applyCorrection == nil else {
                    throw UserFacingError("Smoke: extracted text is missing or read-only")
                }
                if overlay.lines.count > 1 {
                    editor.setSelectedRange(NSRange(location: (editor.string as NSString).length - 1, length: 0))
                    guard overlay.reviewBox == overlay.lines.last?.rect else {
                        throw UserFacingError("Smoke: review did not highlight the original pin or screenshot")
                    }
                }
                let corrected = "Sources/ITools/CaptureTextResult.swift\n本次尚未覆盖安装到 /AppLication"
                editor.selectAll(nil)
                editor.insertText(corrected, replacementRange: editor.selectedRange())
                guard editor.string == corrected else { throw UserFacingError("Smoke: could not correct multiline OCR text") }
            }
            overlay.showText(translate: false)
            guard let panel = owner.childWindows?.compactMap({ $0 as? FloatingToolPanel }).first,
                  panel.styleMask.contains(.resizable), panel.isMovable else {
                throw UserFacingError("Smoke: missing movable and resizable text result")
            }
            panel.setFrame(panel.frame.offsetBy(dx: 20, dy: 10).insetBy(dx: -40, dy: -24), display: true)
            let adjusted = panel.frame
            try checkEditor(panel)
            overlay.showText(translate: true)
            try checkEditor(panel)
            guard panel.parent === owner, panel.frame == adjusted, panel.contentView?.frame.size == adjusted.size,
                  overlay.dismiss(), panel.parent == nil, !panel.isVisible else {
                throw UserFacingError("Smoke: switching to translation lost the adjusted frame or left a child panel open")
            }
        }

        let pin = PinnedImagePanel(image: image, source: AnnotationDocument(image: image), pasteboard: board)
        defer { pin.close() }
        guard let picture = pin.contentView,
              let overlay = picture.subviews.compactMap({ $0 as? CaptureTextOverlay }).first else {
            throw UserFacingError("Smoke: missing pinned text overlay")
        }
        guard overlay.pasteboard === board, picture.menu?.item(withTitle: "提取文字") != nil, picture.menu?.item(withTitle: "翻译") != nil else {
            throw UserFacingError("Smoke: pin text menu or pasteboard is missing")
        }
        try wait("pinned OCR did not start automatically") { !overlay.lines.isEmpty }
        guard let line = overlay.lines.first(where: { $0.text.localizedCaseInsensitiveContains("Monterey") }),
              let range = line.text.range(of: "onter", options: .caseInsensitive),
              line.edges.count == line.text.count + 1, line.edges.first == 0, line.edges.last == 1,
              line.edges == line.edges.sorted() else { throw UserFacingError("Smoke: missing word or invalid character positions") }

        let width = picture.bounds.width
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -2, wheel2: 0, wheel3: 0)!
        wheel.flags = []
        pin.sendEvent(NSEvent(cgEvent: wheel)!)
        guard picture.bounds.width < width else { throw UserFacingError("Smoke: pin did not zoom out") }
        func mouse(_ type: NSEvent.EventType, _ index: String.Index, _ fraction: CGFloat) -> NSEvent {
            let i = line.text.distance(from: line.text.startIndex, to: index)
            let edge = line.edges[i] + (line.edges[i + 1] - line.edges[i]) * fraction
            let point = CGPoint(x: (line.rect.minX + line.rect.width * edge) * picture.bounds.width,
                                y: line.rect.midY * picture.bounds.height)
            return NSEvent.mouseEvent(with: type, location: picture.convert(point, to: nil), modifierFlags: [],
                                      timestamp: 0, windowNumber: pin.windowNumber, context: nil,
                                      eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let down = mouse(.leftMouseDown, range.lowerBound, 0.15)
        guard let parent = picture.superview, picture.hitTest(parent.convert(down.locationInWindow, from: nil)) === picture else {
            throw UserFacingError("Smoke: dragging text would move the pin")
        }
        let last = line.text.index(before: range.upperBound)
        picture.mouseDown(with: down)
        picture.mouseDragged(with: mouse(.leftMouseDragged, last, 0.85))
        picture.mouseUp(with: mouse(.leftMouseUp, last, 0.85))
        let expected = String(line.text[range])
        guard overlay.selectedText == expected else { throw UserFacingError("Smoke: drag selected '\(overlay.selectedText)' instead of '\(expected)'") }
        let copy = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                    timestamp: 0, windowNumber: pin.windowNumber, context: nil,
                                    characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8)!
        guard overlay.bounds.size == picture.bounds.size, pin.performKeyEquivalent(with: copy) else {
            throw UserFacingError("Smoke: pin did not handle Command-C for selected text")
        }
        guard board.string(forType: .string) == expected else { throw UserFacingError("Smoke: selected text was not copied") }
        print("PASS: automatic pinned OCR, wheel zoom and partial-word drag selection copy to a private pasteboard")
        if let visible = pin.screen?.visibleFrame, visible.width > pin.frame.width + 500 {
            pin.setFrameOrigin(CGPoint(x: visible.minX + 12, y: visible.midY - pin.frame.height / 2))
            overlay.showText(translate: true)
            guard let panel = pin.childWindows?.first, panel.frame.minX > pin.frame.maxX,
                  visible.contains(panel.frame), overlay.dismiss() else {
                throw UserFacingError("Smoke: selected text translation covers the pin")
            }
            pin.setFrameOrigin(CGPoint(x: visible.maxX - pin.frame.width - 12, y: pin.frame.minY))
            overlay.showText(translate: false)
            guard let panel = pin.childWindows?.first, panel.frame.maxX < pin.frame.minX,
                  visible.contains(panel.frame), overlay.dismiss() else {
                throw UserFacingError("Smoke: text extraction did not move to the left of a right-aligned pin")
            }
        }
        print("PASS: pin text and translation prefer the right, avoid the image and stay on the pin's display")
        try checkResultPanel(overlay, owner: pin)

        let display = CaptureDisplayGeometry(id: 11, frame: CGRect(origin: .zero, size: image.size), scale: 1)
        let snapshot = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let window = RegionCaptureController.makeWindows(displays: [display], snapshots: [snapshot])[0]
        defer { window.close() }
        let view = window.contentView as! RegionCaptureWorkspace
        let region = view.canvas.imageText
        region.pasteboard = board
        view.document.captureRegion = CGRect(x: 10, y: 125, width: 600, height: 200)
        view.refreshSelection()
        func contains(_ word: String) -> Bool { region.lines.contains { $0.text.localizedCaseInsensitiveContains(word) } }
        try wait("selected region OCR did not return both lines") { contains("Intel") && contains("Monterey") }
        guard !contains("Synthetic") else { throw UserFacingError("Smoke: OCR included text outside the screenshot") }
        let original = view.document.captureRegion
        func select(_ type: NSEvent.EventType, line: CaptureTextLine, atEnd: Bool) -> NSEvent {
            let rect = region.rect(line.rect)
            let point = CGPoint(x: atEnd ? rect.maxX : rect.minX, y: rect.midY)
            return NSEvent.mouseEvent(with: type, location: region.convert(point, to: nil), modifierFlags: [],
                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 2, clickCount: 1, pressure: 1)!
        }
        view.canvas.mouseDown(with: select(.leftMouseDown, line: region.lines.last!, atEnd: true))
        view.canvas.mouseDragged(with: select(.leftMouseDragged, line: region.lines.first!, atEnd: false))
        view.canvas.mouseUp(with: select(.leftMouseUp, line: region.lines.first!, atEnd: false))
        var scrolling = false
        view.onScroll = { _, _, _, _, _ in scrolling = true }
        view.canvas.scrollWheel(with: RegionCaptureSmokeChecks.wheel(in: window, at: .init(x: 220, y: 250)))
        guard !scrolling, region.bounds.size == view.canvas.bounds.size, original == view.document.captureRegion,
              region.selectedText == region.lines.map(\.text).joined(separator: "\n") else {
            throw UserFacingError("Smoke: reverse text selection moved the region or missed a line")
        }
        region.copySelection()
        guard board.string(forType: .string) == region.selectedText else { throw UserFacingError("Smoke: multiline copy failed") }
        print("PASS: reverse multiline selection copies in reading order without moving the screenshot boundary")
        view.document.add(.init(tool: .redact, points: [CGPoint(x: 15, y: 220), CGPoint(x: 600, y: 315)], color: .black, width: 4))
        view.refreshSelection()
        guard region.selectedText.isEmpty, region.lines.isEmpty else { throw UserFacingError("Smoke: redaction did not clear selection") }
        try wait("region OCR retained redacted text") { !contains("Intel") && contains("Monterey") }
        print("PASS: region OCR excludes outside text and discards stale recognition after redaction")
        try checkResultPanel(region, owner: window)
        print("PASS: pinned and capture text panels keep position and size for translation, then detach cleanly")
    }
}
