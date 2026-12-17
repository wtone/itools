import AppKit

let stage = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let platform = CommandLine.arguments[3] == "arm64" ? "Apple Silicon" : "Intel"
let blue = NSColor(srgbRed: 0.12, green: 0.35, blue: 0.82, alpha: 1)
let ink = NSColor(srgbRed: 0.09, green: 0.15, blue: 0.26, alpha: 1)

for scale in [1, 2] {
    let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 346 * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(scale))
    transform.concat()
    NSGradient(starting: .white, ending: blue.blended(withFraction: 0.92, of: .white)!)!
        .draw(in: NSRect(x: 0, y: 0, width: 600, height: 346), angle: -75)

    func label(_ text: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
        let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                                .foregroundColor: color])
        line.draw(at: NSPoint(x: (600 - line.size().width) / 2, y: y))
    }
    label("安装 iTools", 279, 25, .semibold, ink)
    label("将左侧的 iTools 拖入右侧的应用程序文件夹", 248, 14, .regular, ink)
    label("iTools  \(version)    ·    \(platform)    ·    macOS 12+", 25, 12, .medium, blue)

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 265, y: 171))
    arrow.line(to: NSPoint(x: 335, y: 171))
    arrow.move(to: NSPoint(x: 319, y: 187))
    arrow.line(to: NSPoint(x: 335, y: 171))
    arrow.line(to: NSPoint(x: 319, y: 155))
    arrow.lineWidth = 4
    arrow.lineJoinStyle = .round
    arrow.lineCapStyle = .round
    blue.setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let filename = scale == 1 ? "installer.png" : "installer@2x.png"
    try canvas.representation(using: .png, properties: [:])!.write(to: stage.appendingPathComponent(filename))
}
