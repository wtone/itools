import AppKit

let stage = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let platform = CommandLine.arguments[3] == "arm64" ? "Apple 芯片" : "Intel"
let height = 484
let top = CGFloat(height)
let blue = NSColor(srgbRed: 0.12, green: 0.35, blue: 0.82, alpha: 1)
let ink = NSColor(srgbRed: 0.09, green: 0.15, blue: 0.26, alpha: 1)

for scale in [1, 2] {
    let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: height * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(scale))
    transform.concat()
    NSGradient(starting: .white, ending: blue.blended(withFraction: 0.92, of: .white)!)!
        .draw(in: NSRect(x: 0, y: 0, width: 600, height: top), angle: -75)

    func label(_ text: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, x: CGFloat? = nil) {
        let line = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                                .foregroundColor: color])
        line.draw(at: NSPoint(x: x ?? (600 - line.size().width) / 2, y: y))
    }
    label("将 iTools 拖到右侧文件夹", top - 61, 25, .semibold, ink)
    label("拷贝完成后，从「应用程序」打开 iTools。", top - 91, 15, .regular, ink)
    label("iTools  \(version)    ·    \(platform)    ·    macOS 12+", 14, 12, .medium, blue)

    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: 24, y: 46, width: 552, height: 176), xRadius: 16, yRadius: 16).fill()
    label("首次打开提示「Apple 无法验证」？", 183, 16, .semibold, ink, x: 46)
    let steps = [
        "点「完成」。确认来源可信且文件未被篡改后再继续。",
        "打开「系统设置」→「隐私与安全性」，向下滚动到「安全性」。",
        "在 iTools.app 旁点「仍要打开」，按提示验证身份并确认打开。"
    ]
    for (index, step) in steps.enumerated() {
        let y = 153 - CGFloat(index) * 29
        label(String(index + 1), y, 14, .bold, blue, x: 46)
        label(step, y, 14, .regular, ink, x: 69)
    }
    label("若提示应用已损坏、将损害电脑或含恶意软件，请停止安装。", 65, 13, .medium,
          NSColor(srgbRed: 0.62, green: 0.25, blue: 0.04, alpha: 1), x: 46)

    let arrowY = top - 175
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 265, y: arrowY))
    arrow.line(to: NSPoint(x: 335, y: arrowY))
    arrow.move(to: NSPoint(x: 319, y: arrowY + 16))
    arrow.line(to: NSPoint(x: 335, y: arrowY))
    arrow.line(to: NSPoint(x: 319, y: arrowY - 16))
    arrow.lineWidth = 4
    arrow.lineJoinStyle = .round
    arrow.lineCapStyle = .round
    blue.setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()
    let filename = scale == 1 ? "installer.png" : "installer@2x.png"
    try canvas.representation(using: .png, properties: [:])!.write(to: stage.appendingPathComponent(filename))
}
