import AppKit
import ScreenCaptureKit

/// 从窗口独立捕获的 alpha 提取外轮廓，不猜测系统或第三方窗口的圆角半径。
enum ScreenshotWindowOutline {
    // SCStreamConfiguration.backgroundColor 为 assign，必须持有到异步捕获完成。
    static let captureBackgroundColor = CGColor(gray: 0, alpha: 0)

    static func path(image: CGImage, in rect: CGRect) -> CGPath? {
        let width = image.width, height = image.height
        guard width > 1, height > 1 else { return nil }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        guard let data = context.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        defer { withExtendedLifetime(context) {} }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var left: [CGPoint] = [], right: [CGPoint] = []
        // 按行取最外侧不透明像素，保留异形外缘而不将文字内部透明区域挖空。
        for row in 0..<height {
            if Task.isCancelled { return nil }
            var first = 0, last = width - 1
            while first < width && bytes[(row * width + first) * 4 + 3] < 128 { first += 1 }
            guard first < width else { continue }
            while last > first && bytes[(row * width + last) * 4 + 3] < 128 { last -= 1 }
            let y0 = rect.maxY - CGFloat(row) / CGFloat(height) * rect.height
            let y1 = rect.maxY - CGFloat(row + 1) / CGFloat(height) * rect.height
            let x0 = rect.minX + CGFloat(first) / CGFloat(width) * rect.width
            let x1 = rect.minX + CGFloat(last + 1) / CGFloat(width) * rect.width
            left += [CGPoint(x: x0, y: y0), CGPoint(x: x0, y: y1)]
            right += [CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1)]
        }
        guard let start = left.first else { return nil }
        let path = CGMutablePath()
        path.move(to: start)
        for point in left.dropFirst() { path.addLine(to: point) }
        for point in right.reversed() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    static func mask(_ image: NSImage, selection: CGRect, outline: CGPath?) -> NSImage {
        guard let outline, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.scaleBy(x: CGFloat(cg.width) / selection.width, y: CGFloat(cg.height) / selection.height)
        ctx.translateBy(x: -selection.minX, y: -selection.minY)
        ctx.addPath(outline)
        ctx.clip()
        ctx.draw(cg, in: selection)
        guard let result = ctx.makeImage() else { return image }
        return NSImage(cgImage: result, size: selection.size)
    }
}

@MainActor
final class ScreenshotWindowOutlineSource {
    private let windows: [SCWindow]
    private let primaryHeight: CGFloat
    private var cache: [CGWindowID: CGPath] = [:]
    init(windows: [SCWindow], primaryHeight: CGFloat) {
        self.windows = windows; self.primaryHeight = primaryHeight
    }
    static func make(windowFrames: [CGRect]) async -> ScreenshotWindowOutlineSource? {
        guard let screen = NSScreen.screens.first,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let source = ScreenshotWindowOutlineSource(windows: content.windows, primaryHeight: screen.frame.height)
        // 菜单在遮罩取得焦点后会消失，必须在截图会话激活之前缓存其真实轮廓。
        for window in content.windows where window.windowLayer > 0 && window.windowLayer <= NSWindow.Level.popUpMenu.rawValue {
            let rect = ScreenshotWindowCandidate.appKitRect(from: window.frame, primaryScreenHeight: screen.frame.height)
            if windowFrames.contains(rect) {
                _ = await source.outline(for: CGRect(origin: .zero, size: rect.size), screenFrame: rect)
            }
        }
        return source
    }
    func outline(for localRect: CGRect, screenFrame: CGRect) async -> CGPath? {
        guard !Task.isCancelled else { return nil }
        guard let target = windows.first(where: {
            let rect = ScreenshotWindowCandidate.appKitRect(from: $0.frame, primaryScreenHeight: primaryHeight).intersection(screenFrame)
                .offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
            return abs(rect.minX - localRect.minX) < 1 && abs(rect.minY - localRect.minY) < 1
                && abs(rect.width - localRect.width) < 1 && abs(rect.height - localRect.height) < 1
        }) else { return nil }
        let fullRect = ScreenshotWindowCandidate.appKitRect(from: target.frame, primaryScreenHeight: primaryHeight)
            .offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        var offset = CGAffineTransform(translationX: fullRect.minX, y: fullRect.minY)
        if let cached = cache[target.windowID] { return cached.copy(using: &offset) }
        let config = SCStreamConfiguration()
        config.width = max(2, Int(target.frame.width * 2)); config.height = max(2, Int(target.frame.height * 2))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.includeChildWindows = false
        config.backgroundColor = ScreenshotWindowOutline.captureBackgroundColor
        guard let captured = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config) else { return nil }
        guard !Task.isCancelled else { return nil }
        let size = fullRect.size
        let worker = Task.detached(priority: .userInitiated) {
            ScreenshotWindowOutline.path(image: captured, in: CGRect(origin: .zero, size: size))
        }
        let path = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, let path else { return nil }
        cache[target.windowID] = path
        return path.copy(using: &offset)
    }
}
