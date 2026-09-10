import AppKit
import ScreenCaptureKit

/// 真实状态图像捕获适配；由预览缓存按需调用，不参与点击或排序。
@MainActor
enum OrganizerImageCapture {
    /// 排除状态项宿主后捕获系统合成背景，避免独立窗口捕获丢失透明层下的壁纸。
    static func menuBarBackground(near frame: CGRect, items: [OrganizedMenuItem]) async throws -> (image: NSImage, frame: CGRect, icons: [CGWindowID: NSImage])? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) else { return nil }
        let bounds = CGRect(x: display.frame.minX, y: display.frame.minY, width: display.frame.width, height: frame.height)
        let owners = Set(OrganizerItemCatalog.windows().filter {
            ($0[kCGWindowLayer as String] as? Int) == 25 && OrganizerItemCatalog.frame($0)?.intersects(bounds) == true
        }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
        let excluded = content.applications.filter { owners.contains($0.processID) }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        filter.includeMenuBar = true
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(origin: .zero, size: bounds.size)
        config.width = max(1, Int(bounds.width * scale))
        config.height = max(1, Int(bounds.height * scale))
        config.showsCursor = false
        config.captureResolution = .best
        let pixels = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        let visibleFilter = SCContentFilter(display: display, excludingWindows: [])
        visibleFilter.includeMenuBar = true
        let visible = try await SCScreenshotManager.captureImage(contentFilter: visibleFilter, configuration: config)
        try Task.checkCancellation()
        var icons: [CGWindowID: NSImage] = [:]
        for item in items where bounds.contains(item.frame) {
            let crop = CGRect(x: (item.frame.minX - bounds.minX) * scale,
                              y: (item.frame.minY - bounds.minY) * scale,
                              width: item.frame.width * scale, height: item.frame.height * scale).integral
            if let icon = visible.cropping(to: crop) { icons[item.id] = NSImage(cgImage: icon, size: item.frame.size) }
        }
        return (NSImage(cgImage: pixels, size: bounds.size), bounds, icons)
    }

    /// 拒绝窗口移动或离屏捕获返回的纯色帧，不用空白覆盖已缓存的真实图标。
    static func previewImage(_ pixels: CGImage, size: CGSize) -> NSImage? {
        var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        guard let context = CGContext(data: &bytes, width: 16, height: 16, bitsPerComponent: 8,
                                      bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        let hasDetail = (0..<4).contains { channel in
            let values = stride(from: channel, to: bytes.count, by: 4).map { Int(bytes[$0]) }
            return (values.max() ?? 0) - (values.min() ?? 0) > 12
        }
        guard hasDetail else { return nil }
        let template = isMonochromeGlyph(pixels)
        let content = template ? trimmedGlyph(pixels, size: size) : nil
        let image = NSImage(cgImage: content?.pixels ?? pixels, size: content?.size ?? size)
        image.isTemplate = template
        return image
    }

    /// 状态项画布常有不对称透明边距；只裁透明边，不重绘或替换原图标。
    private static func trimmedGlyph(_ image: CGImage, size: CGSize) -> (pixels: CGImage, size: CGSize)? {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 8 {
                minX = min(minX, x); minY = min(minY, y)
                maxX = max(maxX, x); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let bounds = CGRect(x: max(0, minX - 1), y: max(0, minY - 1),
            width: min(width, maxX + 2) - max(0, minX - 1),
            height: min(height, maxY + 2) - max(0, minY - 1))
        guard let crop = image.cropping(to: bounds) else { return nil }
        return (crop, CGSize(width: size.width * bounds.width / CGFloat(width),
                             height: size.height * bounds.height / CGFloat(height)))
    }

    /// 仅透明背景的单色图形随外观着色；彩色状态及不透明截图保留原色。
    static func isMonochromeGlyph(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var transparent = 0, visible = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[i + 3] < 16 { transparent += 1; continue }
            visible += 1
            let channels = [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
            if channels.max()! - channels.min()! > 12 { return false }
        }
        return visible > 0 && transparent > width * height / 10
    }

    /// 同一次展开内获取真实状态图；后台逐项捕获，不截图整个桌面。
    static func images(for items: [OrganizedMenuItem]) async throws -> [CGWindowID: NSImage] {
        var result: [CGWindowID: NSImage] = [:]
        try Task.checkCancellation()
        let frames = OrganizerItemCatalog.windows()
        let windows = items.filter { OrganizerItemCatalog.currentFrame($0.id, in: frames) == $0.frame }
            .map { ThawWindowCapture.Window(id: $0.id, bounds: $0.frame) }
        let captured = await ThawWindowCapture.images(for: windows)
        try Task.checkCancellation()
        let afterCapture = OrganizerItemCatalog.windows()
        for item in items where OrganizerItemCatalog.currentFrame(item.id, in: afterCapture) == item.frame {
            if let pixels = captured[item.id] { result[item.id] = previewImage(pixels, size: item.frame.size) }
        }
        if result.count == items.count { return result }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        for item in items {
            try Task.checkCancellation()
            guard result[item.id] == nil, OrganizerItemCatalog.currentFrame(item.id) == item.frame,
                  let window = content.windows.first(where: { $0.windowID == item.id }), window.frame == item.frame else { continue }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            config.width = max(1, Int(filter.contentRect.width * scale))
            config.height = max(1, Int(filter.contentRect.height * scale))
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.captureResolution = .best
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                if OrganizerItemCatalog.currentFrame(item.id) == item.frame {
                    result[item.id] = previewImage(image, size: item.frame.size)
                }
            }
        }
        // macOS 的托管状态项不一定出现在 SCWindow 列表中。对可见项目仅捕获菜单栏条带后裁剪。
        let onScreenIDs = Set(OrganizerItemCatalog.windows().filter { $0[kCGWindowIsOnscreen as String] as? Bool == true }.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        for display in content.displays {
            let strip = CGRect(x: display.frame.minX, y: display.frame.minY, width: display.frame.width, height: min(64, display.frame.height))
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID }
            let rightOfNotch = screen?.auxiliaryTopRightArea
            let missing = items.filter { item in
                guard result[item.id] == nil, onScreenIDs.contains(item.id), strip.contains(item.frame),
                      OrganizerItemCatalog.currentFrame(item.id) == item.frame else { return false }
                if let rightOfNotch { return item.frame.minX >= rightOfNotch.minX && item.frame.maxX <= rightOfNotch.maxX }
                return true
            }
            guard !missing.isEmpty else { continue }
            try Task.checkCancellation()
            let filter = SCContentFilter(display: display, excludingWindows: [])
            filter.includeMenuBar = true
            let scale = CGFloat(filter.pointPixelScale)
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: 0, y: 0, width: strip.width, height: strip.height)
            config.width = max(1, Int(strip.width * scale))
            config.height = max(1, Int(strip.height * scale))
            config.showsCursor = false
            config.captureResolution = .best
            guard let stripImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { continue }
            let afterCapture = OrganizerItemCatalog.windows()
            for item in missing {
                guard OrganizerItemCatalog.currentFrame(item.id, in: afterCapture) == item.frame else { continue }
                let crop = CGRect(x: (item.frame.minX - strip.minX) * scale, y: (item.frame.minY - strip.minY) * scale,
                                  width: item.frame.width * scale, height: item.frame.height * scale).integral
                if let image = stripImage.cropping(to: crop) { result[item.id] = previewImage(image, size: item.frame.size) }
            }
        }
        return result
    }

}
