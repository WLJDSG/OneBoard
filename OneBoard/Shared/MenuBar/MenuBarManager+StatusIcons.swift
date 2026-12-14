import AppKit
import OneBoardDesignSystem

extension MenuBarManager {
    // MARK: - 图标

    @MainActor
    func createMenuBarIcon() -> NSImage {
        let manager = OneBoardThemeManager.shared
        if let custom = manager.customIcon(for: "app.menubar") {
            switch custom.kind {
            case .sfSymbol:
                let cfg = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .medium)
                if let img = NSImage(systemSymbolName: custom.value, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                    img.isTemplate = true
                    return img
                }
            case .emoji:
                let emoji = custom.value
                let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
                    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14)]
                    let attr = NSAttributedString(string: emoji, attributes: attrs)
                    let size = attr.size()
                    attr.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
                    return true
                }
                image.isTemplate = false
                return image
            case .image:
                if let loaded = manager.loadAssetImage(relativePath: custom.value, themeID: manager.effectiveTheme.id) {
                    let resized = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
                        loaded.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
                        return true
                    }
                    resized.isTemplate = false
                    return resized
                }
            }
        }
        return Self.oneBoardMenuBarIcon()
    }

    static func oneBoardMenuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setStroke()
            ctx.setLineWidth(1.4)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Lucide layers 风格：干净细腻的等距叠层线条
            let topDiamond = CGMutablePath()
            topDiamond.move(to: CGPoint(x: 9.0, y: 15.6))
            topDiamond.addLine(to: CGPoint(x: 15.4, y: 12.2))
            topDiamond.addLine(to: CGPoint(x: 9.0, y: 8.8))
            topDiamond.addLine(to: CGPoint(x: 2.6, y: 12.2))
            topDiamond.closeSubpath()
            ctx.addPath(topDiamond)
            ctx.strokePath()

            let midChevron = CGMutablePath()
            midChevron.move(to: CGPoint(x: 2.6, y: 9.0))
            midChevron.addLine(to: CGPoint(x: 9.0, y: 5.6))
            midChevron.addLine(to: CGPoint(x: 15.4, y: 9.0))
            ctx.addPath(midChevron)
            ctx.strokePath()

            let bottomChevron = CGMutablePath()
            bottomChevron.move(to: CGPoint(x: 2.6, y: 5.8))
            bottomChevron.addLine(to: CGPoint(x: 9.0, y: 2.4))
            bottomChevron.addLine(to: CGPoint(x: 15.4, y: 5.8))
            ctx.addPath(bottomChevron)
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func calendarIcon(for date: Date = Date()) -> NSImage {
        let dayText = "\(Calendar.current.component(.day, from: date))"
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.black.setStroke()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // Tabler / Lucide calendar 风格：细线轮廓 + 顶部装订针 + 分割线
            let bodyRect = NSRect(x: 2.2, y: 1.8, width: 13.6, height: 12.6)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.8, yRadius: 2.8)
            bodyPath.lineWidth = 1.35
            bodyPath.stroke()

            ctx.setLineWidth(1.25)
            ctx.move(to: CGPoint(x: bodyRect.minX + 0.5, y: 11.1))
            ctx.addLine(to: CGPoint(x: bodyRect.maxX - 0.5, y: 11.1))
            ctx.move(to: CGPoint(x: 6.0, y: 13.5))
            ctx.addLine(to: CGPoint(x: 6.0, y: 16.0))
            ctx.move(to: CGPoint(x: 12.0, y: 13.5))
            ctx.addLine(to: CGPoint(x: 12.0, y: 16.0))
            ctx.strokePath()

            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 8.4, weight: .semibold),
                .foregroundColor: NSColor.black,
            ]
            let attr = NSAttributedString(string: dayText, attributes: attributes)
            let size = attr.size()
            let lowerHeight: CGFloat = 9.3
            attr.draw(at: NSPoint(x: (18.0 - size.width) / 2.0, y: bodyRect.minY + (lowerHeight - size.height) / 2.0))
            return true
        }
        image.isTemplate = true
        return image
    }

    static func macStatusFallbackIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let bezel = NSBezierPath(roundedRect: NSRect(x: 1.7, y: 1.7, width: 14.6, height: 14.6), xRadius: 3.2, yRadius: 3.2)
            bezel.lineWidth = 1.35
            bezel.stroke()

            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.setLineWidth(1.45)
            ctx.setLineCap(.round)
            let bars: [(CGFloat, CGFloat, CGFloat)] = [
                (5.6, 6.0, 11.2),
                (9.0, 5.0, 13.0),
                (12.4, 6.8, 11.8),
            ]
            for (x, y0, y1) in bars {
                ctx.move(to: CGPoint(x: x, y: y0))
                ctx.addLine(to: CGPoint(x: x, y: y1))
            }
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func macStatusMetricImage(symbolName: String, text: String, reservedTemplate: String) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let reservedWidth = ceil((reservedTemplate as NSString).size(withAttributes: attributes).width)
        let padding: CGFloat = 2.0
        let symbolWidth: CGFloat = 13.0
        let gap: CGFloat = 3.5
        let width = ceil(padding + symbolWidth + gap + reservedWidth + padding)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))

        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            if let symbol {
                let scale = min(symbolWidth / symbol.size.width, 13.0 / symbol.size.height)
                let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                symbol.draw(in: NSRect(x: padding + (symbolWidth - size.width) / 2.0, y: (18.0 - size.height) / 2.0, width: size.width, height: size.height))
            }
            let textSize = (text as NSString).size(withAttributes: attributes)
            let x = width - padding - textSize.width
            let y = (18.0 - textSize.height) / 2.0
            (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func menuSymbol(_ name: String) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) else { return nil }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let scale = min(16 / symbol.size.width, 16 / symbol.size.height)
            let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.draw(in: NSRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        return image
    }

    static func networkImage(upload: Double, download: Double) -> NSImage {
        func speed(_ value: Double) -> String {
            guard value.isFinite, value > 0 else { return "0 K/s" }
            var amount = value / 1024
            let units = ["K/s", "M/s", "G/s", "T/s"]
            var index = 0
            while amount >= 1000 && index < units.count - 1 { amount /= 1024; index += 1 }
            if amount >= 1000 { return "999 " + units[index] }
            return index == 0 || amount >= 10
                ? String(format: "%d %@", Int(amount), units[index])
                : String(format: "%.1f %@", amount, units[index])
        }
        let lines = [speed(upload), speed(download)]
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8.6, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let width: CGFloat = 53
        let rightEdge: CGFloat = 50.5
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.88).cgColor)
                ctx.setLineWidth(1.2)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                // Sleek Lucide-style up arrow (top row)
                ctx.move(to: CGPoint(x: 4.5, y: 10.6))
                ctx.addLine(to: CGPoint(x: 4.5, y: 15.2))
                ctx.move(to: CGPoint(x: 2.7, y: 13.4))
                ctx.addLine(to: CGPoint(x: 4.5, y: 15.2))
                ctx.addLine(to: CGPoint(x: 6.3, y: 13.4))
                // Sleek Lucide-style down arrow (bottom row)
                ctx.move(to: CGPoint(x: 4.5, y: 7.4))
                ctx.addLine(to: CGPoint(x: 4.5, y: 2.8))
                ctx.move(to: CGPoint(x: 2.7, y: 4.6))
                ctx.addLine(to: CGPoint(x: 4.5, y: 2.8))
                ctx.addLine(to: CGPoint(x: 6.3, y: 4.6))
                ctx.strokePath()
            }
            for (index, line) in lines.enumerated() {
                let textWidth = (line as NSString).size(withAttributes: attributes).width
                let x = max(9.5, rightEdge - textWidth)
                (line as NSString).draw(at: NSPoint(x: x, y: index == 0 ? 8.8 : 0.0), withAttributes: attributes)
            }
            return true
        }
        image.isTemplate = true
        return image
    }

}
