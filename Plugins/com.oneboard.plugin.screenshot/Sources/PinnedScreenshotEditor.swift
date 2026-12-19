import AppKit
import Combine

/// 贴图只持有已输出的图片和必要的编辑图层。没有标注时成品本身就是底图。
@MainActor
struct PinnedScreenshotDocument {
    let image: NSImage
    let baseImage: NSImage
    let layers: [AnnotationLayer]
    let displaySize: CGSize
    let isLongScreenshot: Bool

    init?(image: NSImage, baseImage: NSImage?, layers: [AnnotationLayer], displaySize: CGSize, isLongScreenshot: Bool) {
        guard displaySize.width > 0, displaySize.height > 0 else { return nil }
        // renderToImage 生成独立的 NSBitmapImageRep。直接裁剪的 CGImage 会保留原屏的像素，
        // 即使没有标注，也要把这种成品分离出来。底图与成品相同时只保留一份。
        if let baseImage, image !== baseImage, image.representations.first is NSBitmapImageRep {
            self.image = image
        } else {
            guard let pixels = Self.independentPixels(image) else { return nil }
            self.image = NSImage(cgImage: pixels, size: displaySize)
        }
        self.displaySize = displaySize
        self.isLongScreenshot = isLongScreenshot
        if !layers.isEmpty, let baseImage {
            guard let pixels = Self.independentPixels(baseImage) else { return nil }
            self.baseImage = NSImage(cgImage: pixels, size: displaySize)
            self.layers = layers
        } else {
            self.baseImage = self.image
            self.layers = []
        }
    }

    private static func independentPixels(_ image: NSImage) -> CGImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: cg.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return context.makeImage()
    }
}

extension AnnotationLayer {
    /// 图层以图片左上角为原点，选区使用 AppKit 左下角坐标。
    func inPinnedSelection(scale: CGFloat, dx: CGFloat, dy: CGFloat) -> AnnotationLayer {
        var result = self
        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy)
        result.rect = rect.applying(transform)
        result.calloutRect = calloutRect?.applying(transform)
        result.startPoint = startPoint?.applying(transform)
        result.endPoint = endPoint?.applying(transform)
        result.fontSize *= scale
        result.lineWidth *= scale
        return result
    }

    func intersectsPinnedSelection(_ bounds: CGRect) -> Bool {
        let visibleArea = rect.insetBy(dx: -max(1, lineWidth), dy: -max(1, lineWidth))
        return visibleArea.intersects(bounds) || calloutRect?.intersects(bounds) == true
    }
}

/// 仅在编辑窗口存在期间持有。允许先向内裁剪再扩回原图范围，锁定标注后交给已有画布。
@MainActor
final class PinnedImageSelection {
    let bounds: CGRect
    private(set) var preview: NSImage
    private var layers: [AnnotationLayer]
    private var layerObserver: AnyCancellable?

    init(document: PinnedScreenshotDocument, bounds: CGRect) {
        self.bounds = bounds
        preview = document.image
        let scale = bounds.width / max(document.displaySize.width, 1)
        layers = document.layers.map { $0.inPinnedSelection(scale: scale, dx: 0, dy: 0) }
    }

    func restore(in overlay: ScreenshotOverlayContentView, rect: CGRect, service: AnnotationService) {
        layerObserver = nil
        let dx = bounds.minX - rect.minX
        let dy = rect.maxY - bounds.maxY
        let localBounds = CGRect(origin: .zero, size: rect.size)
        let visible = layers.map { $0.inPinnedSelection(scale: 1, dx: dx, dy: dy) }
            .filter { $0.intersectsPinnedSelection(localBounds) }
        service.restoreLayersWithUndoHistory(visible)
        // 锁定前工具栏仍能撤销和清空。同步预览，选区外的图层留到用户最终确认裁剪。
        let ids = Set(visible.map(\.id))
        layerObserver = service.$layers.dropFirst().sink { [weak self, weak overlay] updated in
            guard let self, let overlay, !overlay.isAnnotationLocked else { return }
            let remaining = Set(updated.map(\.id))
            self.layers.removeAll { ids.contains($0.id) && !remaining.contains($0.id) }
            for layer in updated where !self.layers.contains(where: { $0.id == layer.id }) {
                self.layers.append(layer.inPinnedSelection(scale: 1, dx: -dx, dy: -dy))
            }
            let renderer = AnnotationService(baseImage: overlay.screenshot)
            renderer.layers = self.layers
            self.preview = renderer.renderToImage(baseImage: overlay.screenshot, displaySize: self.bounds.size)
            overlay.needsDisplay = true
        }
    }

    func hitsLayer(at point: CGPoint, in rect: CGRect, viewModel: AnnotationViewModel) -> Bool {
        let local = CGPoint(x: point.x - rect.minX, y: rect.maxY - point.y)
        return viewModel.hitTestGenericLayer(at: local) != nil
            || viewModel.annotationService.layers.contains {
                ($0.tool == .text || $0.tool == .callout) && $0.rect.contains(local)
            }
    }
}

@MainActor
final class PinnedScreenshotEditor {
    let original: NSWindow
    let panel: ScreenshotOverlayPanel
    let overlay: ScreenshotOverlayContentView
    let document: PinnedScreenshotDocument

    init(original: NSWindow, document: PinnedScreenshotDocument, screenFrame: CGRect, visibleFrame: CGRect) {
        self.original = original
        self.document = document
        let available = visibleFrame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY).insetBy(dx: 12, dy: 12)
        let size = document.displaySize
        let scale = min(1, available.width / max(1, size.width), max(1, available.height - 80) / max(1, size.height))
        let fit = CGSize(width: size.width * scale, height: size.height * scale)
        let area = CGRect(x: min(max(available.minX, original.frame.midX - screenFrame.minX - fit.width / 2), available.maxX - fit.width),
                          y: min(max(available.minY, original.frame.midY - screenFrame.minY - fit.height / 2), available.maxY - fit.height),
                          width: fit.width, height: fit.height)
        panel = ScreenshotOverlayPanel(screenFrame: screenFrame)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        overlay = ScreenshotOverlayContentView(screenshot: document.baseImage, eventManager: OverlayEventManager(),
                                               toolbarVisibleFrame: available)
        overlay.pinnedSelection = PinnedImageSelection(document: document, bounds: area)
        overlay.selectionModel = ScreenshotSelectionModel(rect: area)
        overlay.magnifierDismissed = true
        overlay.frame = CGRect(origin: .zero, size: screenFrame.size)
        panel.contentView = overlay
        overlay.showSelectionToolbarIfNeeded()
    }

    func show() {
        original.orderOut(nil)
        if let surface = ScreenshotColorSurface(image: document.baseImage, frame: panel.convertToScreen(overlay.selectionBounds)) {
            ScreenshotColorSampler.shared.surfaces = [surface]
        }
        ScreenshotCaptureService.presentOverlays([panel], at: NSEvent.mouseLocation)
    }

    func close(restore: Bool = true) {
        ScreenshotColorSampler.shared.surfaces = []
        overlay.closeOverlayWindow()
        if restore { original.orderFrontRegardless() }
    }
}
