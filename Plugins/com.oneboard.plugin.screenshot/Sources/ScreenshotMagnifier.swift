import AppKit

/// 绘制在截图遮罩内部，不创建会抢走鼠标事件的独立窗口。
enum ScreenshotMagnifier {
    static let size = CGSize(width: 180, height: 268)

    static func panelFrame(at point: CGPoint, in bounds: CGRect) -> CGRect {
        var x = point.x + 22
        var y = point.y - size.height - 22
        if x + size.width > bounds.maxX - 8 { x = point.x - size.width - 22 }
        if y < bounds.minY + 8 { y = point.y + 22 }
        x = max(bounds.minX + 8, min(x, bounds.maxX - size.width - 8))
        y = max(bounds.minY + 8, min(y, bounds.maxY - size.height - 8))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    static func draw(surface: ScreenshotColorSurface, at point: CGPoint, in bounds: CGRect, hex: Bool) {
        guard let sample = surface.sample(at: point), let pixel = surface.pixelPosition(at: point),
              let region = surface.magnifiedRegion(at: point),
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let panel = panelFrame(at: point, in: bounds)
        let zoom = CGRect(x: panel.minX, y: panel.maxY - size.width, width: size.width, height: size.width)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
        panel.fill()
        let scale = zoom.width / 25
        ctx.interpolationQuality = .none
        ctx.draw(region.image, in: CGRect(x: zoom.minX + region.offset.x * scale,
            y: zoom.maxY - (region.offset.y + CGFloat(region.image.height)) * scale,
            width: CGFloat(region.image.width) * scale, height: CGFloat(region.image.height) * scale))
        NSColor.systemBlue.withAlphaComponent(0.45).setFill()
        CGRect(x: zoom.midX - scale / 2, y: zoom.minY, width: scale, height: zoom.height).fill()
        CGRect(x: zoom.minX, y: zoom.midY - scale / 2, width: zoom.width, height: scale).fill()
        sample.color.setFill()
        let center = CGRect(x: zoom.midX - scale / 2, y: zoom.midY - scale / 2, width: scale, height: scale)
        center.fill()
        NSColor.white.setStroke()
        NSBezierPath(rect: center.insetBy(dx: 0.5, dy: 0.5)).stroke()
        NSColor.gray.setStroke()
        NSBezierPath(rect: panel.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let lines = ["坐标: \(Int(pixel.x)),\(Int(pixel.y))",
                     hex ? sample.hexText : "RGB:\(sample.red),\(sample.green),\(sample.blue)",
                     L10n.tr("按 ⌘ + C 复制色值"), L10n.tr("按 Shift 切换 RGB/HEX")]
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                                                   .foregroundColor: NSColor.white]
        for (index, line) in lines.enumerated() {
            let text = line as NSString
            text.draw(at: CGPoint(x: panel.midX - text.size(withAttributes: attrs).width / 2,
                                  y: zoom.minY - 20 - CGFloat(index) * 20), withAttributes: attrs)
        }
    }
}
