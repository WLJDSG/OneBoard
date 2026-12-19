import AppKit

struct ScreenshotSampledColor: Equatable {
    let red: Int
    let green: Int
    let blue: Int
    var text: String { "RGB(\(red), \(green), \(blue))" }
    var hexText: String { String(format: "#%02X%02X%02X", red, green, blue) }
    var color: NSColor { NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1) }
}

/// 坐标采用 AppKit 屏幕坐标；像素采样使用原始截图，避免吸到遮罩或取色提示自身。
struct ScreenshotColorSurface {
    let image: NSImage
    private(set) var frame: CGRect
    private let pixels: CGContext
    private let normalized: CGImage

    init?(image: NSImage, frame: CGRect) {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                      bytesPerRow: cg.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let normalized = context.makeImage() else { return nil }
        self.image = image; self.frame = frame
        self.pixels = context
        self.normalized = normalized
    }

    /// 取色器用全局坐标，放大镜用屏幕内坐标。两者只读同一个 sRGB 像素缓冲区。
    func inFrame(_ frame: CGRect) -> Self {
        var copy = self
        copy.frame = frame
        return copy
    }

    func pixelPosition(at point: CGPoint) -> CGPoint? {
        guard frame.width > 0, frame.height > 0, frame.contains(point) else { return nil }
        let x = min(normalized.width - 1, Int((point.x - frame.minX) / frame.width * CGFloat(normalized.width)))
        let y = min(normalized.height - 1, Int((frame.maxY - point.y) / frame.height * CGFloat(normalized.height)))
        return CGPoint(x: x, y: y)
    }

    /// 边缘区域保留空白偏移，保证十字中心始终指向真实鼠标像素。
    func magnifiedRegion(at point: CGPoint, side: Int = 25) -> (image: CGImage, offset: CGPoint)? {
        guard let pixel = pixelPosition(at: point), side > 0 else { return nil }
        let requested = CGRect(x: Int(pixel.x) - side / 2, y: Int(pixel.y) - side / 2, width: side, height: side)
        let crop = requested.intersection(CGRect(x: 0, y: 0, width: normalized.width, height: normalized.height))
        guard let image = normalized.cropping(to: crop) else { return nil }
        return (image, CGPoint(x: crop.minX - requested.minX, y: crop.minY - requested.minY))
    }

    func sample(at point: CGPoint) -> ScreenshotSampledColor? {
        guard let pixel = pixelPosition(at: point) else { return nil }
        let x = Int(pixel.x), y = Int(pixel.y)
        // CGContext 的数据已明确为 sRGB RGBA，直接读取；NSBitmapImageRep.colorAt
        // 可能将无 ICC 的表示当作设备色再转换，导致色值二次偏移。
        guard let data = pixels.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let index = y * pixels.bytesPerRow + x * 4
        let alpha = Int(data[index + 3])
        func component(_ offset: Int) -> Int {
            alpha == 0 ? 0 : min(255, Int((Double(data[index + offset]) * 255 / Double(alpha)).rounded()))
        }
        return ScreenshotSampledColor(red: component(0), green: component(1), blue: component(2))
    }
}

@MainActor
final class ScreenshotColorSampler {
    static let shared = ScreenshotColorSampler()
    var surfaces: [ScreenshotColorSurface] = []
    private var panels: [NSPanel] = []
    private var completion: ((NSColor) -> Void)?
    private var previousKeyWindow: NSWindow?
    private var isPreparing = false

    func begin(onPick: @escaping (NSColor) -> Void) {
        guard panels.isEmpty, !isPreparing else { return }
        isPreparing = true
        Task { @MainActor in
            var sources = surfaces
            if sources.isEmpty {
                let capture = ScreenshotCaptureService()
                for (index, screen) in NSScreen.screens.enumerated() {
                    if let image = await capture.captureDisplay(displayNumber: index + 1),
                       let surface = ScreenshotColorSurface(image: image, frame: screen.frame) { sources.append(surface) }
                }
            }
            isPreparing = false
            guard !sources.isEmpty else { NSSound.beep(); return }
            previousKeyWindow = NSApp.keyWindow
            completion = onPick
            for surface in sources {
                let panel = ColorSamplerPanel(contentRect: surface.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                panel.level = .screenSaver
                panel.isOpaque = true; panel.hasShadow = false
                panel.isReleasedWhenClosed = false
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                let view = ColorSamplerView(surface: surface, finish: { self.finish($0) })
                panel.contentView = view
                panel.acceptsMouseMovedEvents = true
                panels.append(panel)
                panel.orderFrontRegardless()
                if surface.frame.contains(NSEvent.mouseLocation) { panel.makeKey(); panel.makeFirstResponder(view) }
            }
        }
    }

    private func finish(_ color: NSColor?) {
        let callback = completion
        completion = nil
        panels.forEach { $0.orderOut(nil); $0.close() }; panels.removeAll()
        previousKeyWindow?.makeKey(); previousKeyWindow = nil
        if let color { callback?(color) }
    }
}

private final class ColorSamplerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class ColorSamplerView: NSView {
    let surface: ScreenshotColorSurface
    let finish: (NSColor?) -> Void
    private var point = NSEvent.mouseLocation
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(surface: ScreenshotColorSurface, finish: @escaping (NSColor?) -> Void) {
        self.surface = surface; self.finish = finish
        super.init(frame: CGRect(origin: .zero, size: surface.frame.size))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) { point = NSEvent.mouseLocation; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { finish(surface.sample(at: NSEvent.mouseLocation)?.color) }
    override func rightMouseDown(with event: NSEvent) { finish(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(nil); return }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c",
           let sampled = surface.sample(at: NSEvent.mouseLocation) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sampled.text, forType: .string)
            finish(sampled.color)
            return
        }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" else { return false }
        keyDown(with: event); return true
    }
    override func draw(_ dirtyRect: NSRect) {
        surface.image.draw(in: bounds)
        guard let sampled = surface.sample(at: point) else { return }
        let local = CGPoint(x: point.x - surface.frame.minX, y: point.y - surface.frame.minY)
        let panel = CGRect(x: max(8, min(local.x + 20, bounds.maxX - 242)),
                           y: max(8, min(local.y - 82, bounds.maxY - 80)), width: 234, height: 72)
        NSColor.black.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: panel, xRadius: 12, yRadius: 12).fill()
        sampled.color.setFill()
        NSBezierPath(roundedRect: CGRect(x: panel.minX + 12, y: panel.minY + 34, width: 20, height: 20), xRadius: 4, yRadius: 4).fill()
        (sampled.text as NSString).draw(at: CGPoint(x: panel.minX + 42, y: panel.minY + 36), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white])
        ("⌘C 复制 · 单击取色 · Esc 取消" as NSString).draw(at: CGPoint(x: panel.minX + 12, y: panel.minY + 12), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.lightGray])
    }
}
