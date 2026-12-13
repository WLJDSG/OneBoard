import AppKit
import ScreenCaptureKit

/// 从窗口独立捕获的 alpha 提取外轮廓，不猜测系统或第三方窗口的圆角半径。
enum ScreenshotWindowOutline {
    // SCStreamConfiguration.backgroundColor 为 assign，必须持有到异步捕获完成。
    static let captureBackgroundColor = CGColor(gray: 0, alpha: 0)
    /// 过滤窗口/菜单外围淡阴影光晕（alpha < ~19%），保留半透明毛玻璃材质（如 30% alpha）。
    static let minimumVisibleAlpha: UInt8 = 48

    static func tightSelectionRect(for selection: CGRect, outline: CGPath?) -> CGRect {
        guard let outline else { return selection }
        let tight = outline.boundingBoxOfPath.intersection(selection).integral
        guard !tight.isNull, tight.width > 10, tight.height > 10 else { return selection }
        return tight
    }

    static func configuration(contentSize: CGSize, pointPixelScale: CGFloat) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let scale = max(1, pointPixelScale)
        config.width = max(2, Int((contentSize.width * scale).rounded(.up)))
        config.height = max(2, Int((contentSize.height * scale).rounded(.up)))
        // 独立窗口捕获默认只缩小、不放大；留白会被 alpha 轮廓误判为透明窗口区域。
        config.scalesToFit = true
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.includeChildWindows = false
        config.backgroundColor = captureBackgroundColor
        return config
    }

    static func path(image: CGImage, in rect: CGRect, clippingTo clip: CGRect? = nil) -> CGPath? {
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
        let visible = rect.intersection(clip ?? rect)
        guard !visible.isNull, !visible.isEmpty else { return CGMutablePath() }
        let path = CGMutablePath()
        func finishRun() {
            guard let start = left.first else { return }
            path.move(to: start)
            for point in left.dropFirst() { path.addLine(to: point) }
            for point in right.reversed() { path.addLine(to: point) }
            path.closeSubpath()
            left.removeAll(keepingCapacity: true); right.removeAll(keepingCapacity: true)
        }
        // 捕获已排除阴影；半透明材质仍是窗口内容，不能用 50% alpha 阈值裁成文字碎片。
        // 按连续行取最外侧可见像素，保留异形外缘和内部文字区域。
        for row in 0..<height {
            if Task.isCancelled { return nil }
            var first = 0, last = width - 1
            while first < width && bytes[(row * width + first) * 4 + 3] < minimumVisibleAlpha { first += 1 }
            guard first < width else { finishRun(); continue }
            while last > first && bytes[(row * width + last) * 4 + 3] < minimumVisibleAlpha { last -= 1 }
            let y0 = min(visible.maxY, rect.maxY - CGFloat(row) / CGFloat(height) * rect.height)
            let y1 = max(visible.minY, rect.maxY - CGFloat(row + 1) / CGFloat(height) * rect.height)
            let x0 = max(visible.minX, rect.minX + CGFloat(first) / CGFloat(width) * rect.width)
            let x1 = min(visible.maxX, rect.minX + CGFloat(last + 1) / CGFloat(width) * rect.width)
            guard x1 > x0, y0 > y1 else { finishRun(); continue }
            left += [CGPoint(x: x0, y: y0), CGPoint(x: x0, y: y1)]
            right += [CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1)]
        }
        finishRun()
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
    private struct CacheKey: Hashable {
        let windowID: CGWindowID
        let screenX: CGFloat
        let screenY: CGFloat
        let screenWidth: CGFloat
        let screenHeight: CGFloat
    }
    private var cache: [CacheKey: CGPath] = [:]
    init(windows: [SCWindow], primaryHeight: CGFloat) {
        self.windows = windows; self.primaryHeight = primaryHeight
    }
    static func make(targets: [ScreenshotWindowTarget]) async -> ScreenshotWindowOutlineSource? {
        guard let screen = NSScreen.screens.first,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        let source = ScreenshotWindowOutlineSource(windows: content.windows, primaryHeight: screen.frame.height)
        // 菜单和瞬态气泡弹窗在遮罩取得焦点后会消失，必须在截图会话激活之前缓存其真实轮廓。
        let targetsByID = Dictionary(targets.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
        for window in content.windows {
            guard let matched = targetsByID[window.windowID],
                  matched.shouldPrecomputeOutline
                    || (window.windowLayer > 0 && window.windowLayer <= NSWindow.Level.popUpMenu.rawValue) else {
                continue
            }
            let rect = ScreenshotWindowCandidate.appKitRect(from: window.frame, primaryScreenHeight: screen.frame.height)
            let precomputeTarget = ScreenshotWindowTarget(
                windowID: window.windowID,
                rect: rect,
                isScreenFallback: matched.isScreenFallback,
                blocksOcclusion: matched.blocksOcclusion,
                requiresOutlineForHitTest: matched.requiresOutlineForHitTest,
                shouldPrecomputeOutline: matched.shouldPrecomputeOutline
            )
            let allowEmptyOutline = window.windowLayer > 0 || matched.requiresOutlineForHitTest
            for display in NSScreen.screens {
                if let target = ScreenshotWindowCandidate.localTargets([precomputeTarget], screenFrame: display.frame).first {
                    _ = await source.outline(for: target, screenFrame: display.frame, allowEmptyOutline: allowEmptyOutline)
                }
            }
        }
        return source
    }

    func cachedOutlines(for screenFrame: CGRect) -> [CGWindowID: CGPath] {
        var result: [CGWindowID: CGPath] = [:]
        for (key, path) in cache where key.screenX == screenFrame.minX
            && key.screenY == screenFrame.minY
            && key.screenWidth == screenFrame.width
            && key.screenHeight == screenFrame.height {
            result[key.windowID] = path
        }
        return result
    }

    func outline(for candidate: ScreenshotWindowTarget, screenFrame: CGRect, allowEmptyOutline: Bool = false) async -> CGPath? {
        guard !Task.isCancelled else { return nil }
        // 两个窗口可有完全相同的边界，SCShareableContent 顺序不代表 WindowServer 层叠顺序。
        guard let target = windows.first(where: { $0.windowID == candidate.windowID }) else { return nil }
        let fullRect = ScreenshotWindowCandidate.appKitRect(from: target.frame, primaryScreenHeight: primaryHeight)
            .offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        let currentVisible = fullRect.intersection(CGRect(origin: .zero, size: screenFrame.size))
        guard currentVisible == candidate.rect else { return nil }
        let key = CacheKey(windowID: target.windowID, screenX: screenFrame.minX, screenY: screenFrame.minY,
                           screenWidth: screenFrame.width, screenHeight: screenFrame.height)
        if let cached = cache[key] { return cached }
        let filter = SCContentFilter(desktopIndependentWindow: target)
        let config = ScreenshotWindowOutline.configuration(contentSize: filter.contentRect.size,
                                                           pointPixelScale: CGFloat(filter.pointPixelScale))
        guard let captured = try? await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: config) else { return nil }
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached(priority: .userInitiated) {
            ScreenshotWindowOutline.path(image: captured, in: fullRect, clippingTo: candidate.rect)
        }
        let path = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled, let path else { return nil }
        if path.isEmpty && !allowEmptyOutline { return nil }
        cache[key] = path
        return path
    }
}
