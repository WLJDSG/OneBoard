// OneBoard appearance adaptation for captured menu bar glyphs.
import AppKit

enum MenuBarGlyphAppearance {
    /// Captures include the status-window padding. Trim only transparent margins,
    /// leaving the actual pixels (including colored artwork and weak Wi-Fi arcs) intact.
    nonisolated static func trimmingTransparentMargins(_ image: CGImage) -> CGImage {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 0 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return image }
        // Retain a small transparent edge for antialiasing and template classification.
        let left = max(0, minX - 2), top = max(0, minY - 2)
        let right = min(width, maxX + 3), bottom = min(height, maxY + 3)
        return image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top)) ?? image
    }

    nonisolated static func presentationSize(for size: CGSize) -> CGSize {
        let ratio = size.width / max(1, size.height)
        let height: CGFloat = ratio > 3 ? 16 : 22
        let scale = min(height / max(1, size.height), 220 / max(1, size.width))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// Wi-Fi uses translucent signal arcs. Keep their relative strengths while
    /// allowing the host to draw a legible foreground in either appearance.
    nonisolated static func wifiTemplateMask(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var transparent = false, alphaSum = 0, luminanceSum = 0
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            let alpha = Int(bytes[offset + 3])
            if alpha < 16 { transparent = true; continue }
            let channels = (0..<3).map { Int(bytes[offset + $0]) * 255 / alpha }
            guard channels.max()! - channels.min()! <= 16 else { return nil }
            alphaSum += alpha
            luminanceSum += Int(bytes[offset])
        }
        guard transparent, alphaSum > 0 else { return nil }
        let lightSource = luminanceSum * 2 >= alphaSum
        var peak = 0
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            let alpha = Int(bytes[offset + 3])
            let strength = lightSource ? Int(bytes[offset]) : alpha - Int(bytes[offset])
            bytes[offset] = 0
            bytes[offset + 1] = 0
            bytes[offset + 2] = 0
            bytes[offset + 3] = UInt8(clamping: strength)
            peak = max(peak, strength)
        }
        guard peak > 0 else { return nil }
        // Absolute opacity conveys disconnected/weak signal state; do not normalize it.
        return context.makeImage()
    }

        nonisolated static func isNeutralGlyph(_ image: CGImage) -> Bool {
            let width = image.width, height = image.height
            guard width > 0, height > 0,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            var minimum = 255, maximum = 0, solid = 0, transparent = 0
            for offset in stride(from: 0, to: width * height * 4, by: 4) {
                let alpha = Int(bytes[offset + 3])
                if alpha < 16 { transparent += 1 }
                guard alpha > 200 else { continue }
                let red = Int(bytes[offset]) * 255 / alpha
                let green = Int(bytes[offset + 1]) * 255 / alpha
                let blue = Int(bytes[offset + 2]) * 255 / alpha
                let low = min(red, green, blue), high = max(red, green, blue)
                guard high - low <= 10 else { return false }
                minimum = min(minimum, low)
                maximum = max(maximum, high)
                solid += 1
            }
            return solid > 0 && transparent > 0 && maximum - minimum <= 32
        }

}
