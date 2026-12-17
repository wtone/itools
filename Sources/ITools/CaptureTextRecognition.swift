import CoreText
import Vision

struct CaptureTextLine {
    let text: String
    let rect: CGRect
    let edges: [CGFloat]
}

struct CaptureTextRecognition {
    let lines: [CaptureTextLine]
    let codes: [String]
    var text: String {
        ([lines.map(\.text).joined(separator: "\n")] + codes).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func recognize(_ image: CGImage, includeCodes: Bool, cancelled: () -> Bool = { false }) throws -> CaptureTextRecognition {
        var lines: [CaptureTextLine] = [], codes: [String] = []
        let height = image.height
        let parts = (height + 3071) / 3072
        for i in 0..<parts {
            if cancelled() { throw CancellationError() }
            try autoreleasepool {
                // Give Vision context on both sides of a seam. Only the tile containing the center owns a result.
                let start = i * height / parts, end = (i + 1) * height / parts
                let top = max(0, start - 192), bottom = min(height, end + 192)
                let crop = CGRect(x: 0, y: top, width: image.width, height: bottom - top)
                guard let tile = parts == 1 ? image : image.cropping(to: crop) else {
                    throw UserFacingError("无法读取长图，请分段识别。")
                }
                func mapped(_ box: CGRect) -> CGRect? {
                    let rect = box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    guard !rect.isEmpty else { return nil }
                    let center = crop.maxY - rect.midY * crop.height
                    guard center >= CGFloat(start), center < CGFloat(end) else { return nil }
                    return CGRect(x: rect.minX, y: (CGFloat(height - bottom) + rect.minY * crop.height) / CGFloat(height),
                                  width: rect.width, height: rect.height * crop.height / CGFloat(height))
                }

                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.usesLanguageCorrection = true
                var requests: [VNRequest] = [request]
                let barcode = includeCodes ? VNDetectBarcodesRequest() : nil
                if let barcode { barcode.symbologies = [.qr]; requests.append(barcode) }
                try VNImageRequestHandler(cgImage: tile).perform(requests)
                for observation in request.results ?? [] {
                    if cancelled() { throw CancellationError() }
                    guard let rect = mapped(observation.boundingBox),
                          let candidate = observation.topCandidates(1).first, !candidate.string.isEmpty else { continue }
                    lines.append(CaptureTextLine(text: candidate.string, rect: rect,
                                                 edges: edges(for: candidate, in: observation.boundingBox)))
                }
                for code in barcode?.results ?? [] where mapped(code.boundingBox) != nil {
                    if let value = code.payloadStringValue { codes.append(value) }
                }
            }
        }

        // Sort nearby fragments left-to-right, keeping separate rows in top-to-bottom order.
        lines.sort { $0.rect.midY > $1.rect.midY }
        var first = 0
        while first < lines.count {
            let row = lines[first].rect
            var end = first + 1
            while end < lines.count {
                let next = lines[end].rect
                guard row.midY - next.midY < min(row.height, next.height) * 0.5 else { break }
                end += 1
            }
            lines[first..<end].sort { $0.rect.minX < $1.rect.minX }
            first = end
        }
        return CaptureTextRecognition(lines: lines, codes: codes)
    }

    private static func edges(for candidate: VNRecognizedText, in rect: CGRect) -> [CGFloat] {
        let text = candidate.string
        let indices = Array(text.indices) + [text.endIndex]
        let count = indices.count - 1
        guard count > 1 else { return [0, 1] }

        // Accurate recognition may return one box for a whole word. Use the glyph advances inside each box.
        let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ]))
        let offsets = indices.map { CTLineGetOffsetForStringIndex(line, $0.utf16Offset(in: text), nil) }
        var edges = [CGFloat](repeating: 0, count: count + 1)
        var start = 0
        func fill(to end: Int, x: CGFloat) {
            let left = edges[start]
            guard end > start, x > left, x < 1 || end == count else { return }
            let width = offsets[end] - offsets[start]
            for i in (start + 1)..<end {
                let t = width > 0 ? (offsets[i] - offsets[start]) / width : CGFloat(i - start) / CGFloat(end - start)
                edges[i] = max(edges[i - 1], min(x, left + (x - left) * t))
            }
            edges[end] = x
            start = end
        }
        var previous: (index: Int, box: CGRect)?
        for i in 0..<count {
            guard !text[indices[i]].isWhitespace,
                  let box = try? candidate.boundingBox(for: indices[i]..<indices[i + 1])?.boundingBox,
                  !box.isEmpty else { continue }
            if let prev = previous, box.minX > prev.box.minX, box.maxX > prev.box.maxX {
                let left = (prev.box.maxX - rect.minX) / rect.width
                let right = (box.minX - rect.minX) / rect.width
                if i == prev.index + 1 {
                    fill(to: i, x: (left + right) / 2)
                } else if left < right {
                    fill(to: prev.index + 1, x: left)
                    fill(to: i, x: right)
                }
            }
            previous = (i, box)
        }
        fill(to: count, x: 1)
        return edges
    }
}
