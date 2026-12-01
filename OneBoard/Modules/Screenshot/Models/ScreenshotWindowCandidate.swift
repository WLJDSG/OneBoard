import AppKit

/// 在遮罩出现前获取窗口顺序；仅保存几何信息，不读取窗口内容。
struct ScreenshotWindowTarget: Equatable {
    let windowID: CGWindowID
    let rect: CGRect
    let isScreenFallback: Bool
    let blocksOcclusion: Bool

    init(windowID: CGWindowID, rect: CGRect, isScreenFallback: Bool = false, blocksOcclusion: Bool = false) {
        self.windowID = windowID
        self.rect = rect
        self.isScreenFallback = isScreenFallback
        self.blocksOcclusion = blocksOcclusion
    }
}

enum ScreenshotWindowCandidate {
    static func snapshot() -> [ScreenshotWindowTarget] {
        guard let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return [] }
        // Dock 的全屏桌面交互层也会出现在 excludeDesktopElements 结果中，且高于普通应用。
        // 按 Bundle ID 解析当前 PID，避免本地化名称以及 Dock 重启导致的误判。
        let dockPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier))
        return targets(from: windows, primaryScreenHeight: primary.frame.height, excludedOwnerPIDs: dockPIDs,
                       screenFrames: NSScreen.screens.map(\.frame))
    }

    static func frames(from windows: [[String: Any]], primaryScreenHeight: CGFloat, excludedOwnerPIDs: Set<pid_t> = []) -> [CGRect] {
        targets(from: windows, primaryScreenHeight: primaryScreenHeight, excludedOwnerPIDs: excludedOwnerPIDs).map(\.rect)
    }

    static func containsInclusive(_ rect: CGRect, point: CGPoint) -> Bool {
        !rect.isNull && !rect.isEmpty
            && point.x >= rect.minX && point.x <= rect.maxX
            && point.y >= rect.minY && point.y <= rect.maxY
    }

    static func targets(from windows: [[String: Any]], primaryScreenHeight: CGFloat,
                        excludedOwnerPIDs: Set<pid_t> = [],
                        excludedWindowIDs: Set<CGWindowID> = [],
                        screenFrames: [CGRect] = []) -> [ScreenshotWindowTarget] {
        // WindowServer 返回前到后顺序；包含全屏启动台（screenSaver）等高层覆盖层，防止穿透命中被遮挡的下层窗口。
        return windows.enumerated().compactMap { index, info in
            if let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
               excludedOwnerPIDs.contains(pid) { return nil }
            let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? CGWindowID(index)
            if excludedWindowIDs.contains(id) { return nil }
            guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  layer >= 0, layer <= NSWindow.Level.screenSaver.rawValue,
                  (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dictionary),
                  rect.width >= 24, rect.height >= 24 else { return nil }
            let frame = appKitRect(from: rect, primaryScreenHeight: primaryScreenHeight)
            // 系统菜单栏、状态项和外观叠加层不是可框选窗口；保留下拉菜单和正常浮窗。
            if (layer == NSWindow.Level.statusBar.rawValue || layer == NSWindow.Level.mainMenu.rawValue),
               screenFrames.contains(where: { frame.maxY >= $0.maxY - 1 && frame.minY >= $0.maxY - 64 }) {
                return nil
            }
            let isFullScreenOverlay = layer >= NSWindow.Level.screenSaver.rawValue
                || screenFrames.contains(where: { frame.width >= $0.width * 0.95 && frame.height >= $0.height * 0.95 })
            return ScreenshotWindowTarget(windowID: id, rect: frame, blocksOcclusion: isFullScreenOverlay)
        }
    }

    static func appKitRect(from quartzRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: quartzRect.minX, y: primaryScreenHeight - quartzRect.maxY,
               width: quartzRect.width, height: quartzRect.height)
    }

    static func localTargets(_ targets: [ScreenshotWindowTarget], screenFrame: CGRect, includeScreenFallback: Bool = false) -> [ScreenshotWindowTarget] {
        var result: [ScreenshotWindowTarget] = targets.compactMap { target in
            guard let rect = localRects([target.rect], screenFrame: screenFrame).first else { return nil }
            return ScreenshotWindowTarget(
                windowID: target.windowID,
                rect: rect,
                isScreenFallback: target.isScreenFallback,
                blocksOcclusion: target.blocksOcclusion
            )
        }
        if includeScreenFallback {
            let fullScreenRect = CGRect(origin: .zero, size: screenFrame.size)
            if fullScreenRect.width >= 24, fullScreenRect.height >= 24,
               result.last?.rect != fullScreenRect {
                result.append(ScreenshotWindowTarget(windowID: 0, rect: fullScreenRect, isScreenFallback: true))
            }
        }
        return result
    }

    static func localRects(_ frames: [CGRect], screenFrame: CGRect) -> [CGRect] {
        frames.compactMap { frame in
            let visible = frame.intersection(screenFrame)
            guard !visible.isNull, visible.width >= 24, visible.height >= 24 else { return nil }
            return visible.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        }
    }
}
