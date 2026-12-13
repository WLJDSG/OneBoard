import AppKit
import SwiftUI

/// 置顶贴图宿主视图：由 AppKit 直接处理左键拖动窗口、双击关闭与滚轮/捏合等比缩放，
/// 避免 SwiftUI 的 onTapGesture 拦截 mouseDown 或 scaleEffect 裁切窗口内容。
final class PinnedScreenshotHostingView: NSHostingView<PinnedScreenshotView> {
    private let onClose: () -> Void
    private let baseSize: CGSize
    private(set) var currentScale: CGFloat = 1.0

    init(image: NSImage, onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.baseSize = CGSize(
            width: max(1, image.size.width),
            height: max(1, image.size.height)
        )
        super.init(rootView: PinnedScreenshotView(image: image, onClose: onClose))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @available(*, unavailable)
    required init(rootView: PinnedScreenshotView) {
        fatalError("init(rootView:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onClose()
            return
        }
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : (event.deltaY * 10.0)
        guard abs(rawDelta) > 0.01 else { return }
        let factor = min(max(1.0 + rawDelta * 0.008, 0.85), 1.15)
        applyZoom(factor: factor)
    }

    override func magnify(with event: NSEvent) {
        let factor = min(max(1.0 + event.magnification, 0.85), 1.15)
        applyZoom(factor: factor)
    }

    func applyZoom(factor: CGFloat) {
        guard let window else { return }
        let result = Self.zoomedFrame(
            currentFrame: window.frame,
            baseSize: baseSize,
            currentScale: currentScale,
            scaleFactor: factor
        )
        currentScale = result.scale
        window.setFrame(result.frame, display: true)
    }

    static func zoomedFrame(
        currentFrame: NSRect,
        baseSize: CGSize,
        currentScale: CGFloat,
        scaleFactor: CGFloat,
        minScale: CGFloat = 0.15,
        maxScale: CGFloat = 5.0
    ) -> (frame: NSRect, scale: CGFloat) {
        let safeBaseW = max(1, baseSize.width)
        let safeBaseH = max(1, baseSize.height)
        let effectiveMinScale = max(minScale, min(48.0 / safeBaseW, 48.0 / safeBaseH))
        let nextScale = min(max(currentScale * scaleFactor, effectiveMinScale), maxScale)
        let nextWidth = max(48, (safeBaseW * nextScale).rounded())
        let nextHeight = max(48, (safeBaseH * nextScale).rounded())
        let nextX = (currentFrame.midX - nextWidth / 2).rounded()
        let nextY = (currentFrame.midY - nextHeight / 2).rounded()
        return (NSRect(x: nextX, y: nextY, width: nextWidth, height: nextHeight), nextScale)
    }
}

/// 置顶贴图视图
struct PinnedScreenshotView: View {
    let image: NSImage
    let onClose: () -> Void
    private let sourcePixels: CGImage?

    init(image: NSImage, onClose: @escaping () -> Void) {
        self.image = image
        self.onClose = onClose
        // 保留原始位图，避免 SwiftUI 按逻辑尺寸重新选择低分辨率 representation。
        self.sourcePixels = image.representations.compactMap { $0 as? NSBitmapImageRep }
            .max { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }?.cgImage
            ?? image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private var screenshotImage: Image {
        if let sourcePixels {
            return Image(decorative: sourcePixels, scale: CGFloat(sourcePixels.width) / max(image.size.width, 1))
        }
        return Image(nsImage: image)
    }

    var body: some View {
        screenshotImage
            .resizable()
            .interpolation(.none)
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
