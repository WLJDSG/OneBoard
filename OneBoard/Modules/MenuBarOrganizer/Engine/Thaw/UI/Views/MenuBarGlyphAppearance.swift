// OneBoard appearance adaptation for captured menu bar glyphs.
import AppKit

enum MenuBarGlyphAppearance {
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
