import AppKit
import SwiftUI

/// 置顶贴图宿主视图：由 AppKit 直接处理左键拖动窗口和双击关闭，
/// 避免 SwiftUI 的 onTapGesture 拦截 mouseDown 导致无边框贴图无法拖动。
final class PinnedScreenshotHostingView: NSHostingView<PinnedScreenshotView> {
    private let onClose: () -> Void

    init(image: NSImage, onClose: @escaping () -> Void) {
        self.onClose = onClose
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

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    var body: some View {
        screenshotImage
            .resizable()
            .interpolation(.none)
            .aspectRatio(contentMode: .fit)
            .scaleEffect(scale)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        let delta = value / lastScale
                        lastScale = value
                        scale = min(max(scale * delta, 0.3), 5.0)
                    }
                    .onEnded { _ in
                        lastScale = 1.0
                    }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
