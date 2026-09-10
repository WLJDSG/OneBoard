import AppKit

// Finder background at 1x and 2x; positions use the same 660 x 420 point canvas as dmg_settings.py.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let width = 660, height = 420
func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
}
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale, pixelsHigh: height * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(scale))
    transform.concat()
    color(0.96, 0.97, 0.985).setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    func text(_ value: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, tint: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        (value as NSString).draw(in: NSRect(x: 24, y: CGFloat(height) - top - size * 1.7,
            width: CGFloat(width) - 48, height: size * 1.7), withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: tint, .paragraphStyle: paragraph
            ])
    }
    text("安装 OneBoard", top: 42, size: 25, weight: .semibold, tint: color(0.15, 0.18, 0.24))
    text("将 OneBoard 拖入右侧的应用程序文件夹", top: 86, size: 13, weight: .regular, tint: color(0.43, 0.47, 0.54))
    for x: CGFloat in [180, 480] {
        let card = NSBezierPath(roundedRect: NSRect(x: x - 78, y: 113, width: 156, height: 158), xRadius: 22, yRadius: 22)
        NSColor.white.setFill()
        card.fill()
        color(0.88, 0.90, 0.94).setStroke()
        card.lineWidth = 1
        card.stroke()
    }
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 306, y: 205))
    arrow.line(to: NSPoint(x: 354, y: 205))
    arrow.move(to: NSPoint(x: 345, y: 214))
    arrow.line(to: NSPoint(x: 354, y: 205))
    arrow.line(to: NSPoint(x: 345, y: 196))
    arrow.lineWidth = 2.5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0.22, 0.36, 0.88).setStroke()
    arrow.stroke()
    text("安装完成后，可在 Finder 中推出此磁盘", top: 351, size: 11, weight: .regular, tint: color(0.50, 0.54, 0.61))
    NSGraphicsContext.restoreGraphicsState()
    let name = scale == 1 ? "installer.png" : "installer@2x.png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
}
