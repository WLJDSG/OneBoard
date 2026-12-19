import AppKit
import CoreImage
import ImageIO
import SwiftUI

private final class LaunchpadOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct LaunchpadWallpaperCacheKey: Equatable {
    let path: String
    let modifiedAt: Date?
}

/// 全屏启动台窗口控制器：缓存静态模糊壁纸替代全屏实时毛玻璃，并提升交互期间 QoS 优先级。
@MainActor
final class LaunchpadWindowController {
    static let shared = LaunchpadWindowController()

    private let viewModel = LaunchpadViewModel.shared
    private var window: NSWindow?
    private var backdropLayer: CALayer?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var globalMouseMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var wheel = LaunchpadWheelAccumulator()
    private var folderWheel = LaunchpadWheelAccumulator()
    private var scrollCooldown: TimeInterval = 0
    private var hideTask: Task<Void, Never>?
    private var wallpaperTask: Task<Void, Never>?
    private var cachedWallpaperKey: LaunchpadWallpaperCacheKey?
    private var cachedWallpaperCGImage: CGImage?
    private var interactiveActivity: NSObjectProtocol?
    private var isLogicallyOpen = false
    private var lastPinchFrame: TimeInterval = 0
    private var latestPinchProgress: CGFloat = 0
    private var interactivePinchOpening: Bool?
    private var pagingPhysics = LaunchpadPagingPhysics()
    private var rawDragOffsetX: CGFloat = 0
    private var folderPagingPhysics = LaunchpadPagingPhysics()
    private var folderRawDragOffsetX: CGFloat = 0

    nonisolated private static let blurCIContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false,
    ])

    var isVisible: Bool {
        isLogicallyOpen && (window?.isVisible == true)
    }

    private init() {
        viewModel.onDismiss = { [weak self] in
            self?.hide()
        }
        refreshWallpaperBackdropIfNeeded(for: activeScreen())
    }

    deinit {
        if let activity = interactiveActivity {
            ProcessInfo.processInfo.endActivity(activity)
        }
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        hideTask?.cancel()
        hideTask = nil
        interactivePinchOpening = nil

        let targetScreen = activeScreen()
        refreshWallpaperBackdropIfNeeded(for: targetScreen)
        beginInteractiveActivity()
        let window = ensureWindow(for: targetScreen)
        let wasVisible = window.isVisible
        if !wasVisible {
            viewModel.prepareForDisplay()
            viewModel.motion.presentationProgress = 0
            window.setFrame(targetScreen.frame, display: true)
            NSApp.activate(ignoringOtherApps: true)
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)
        } else {
            window.setFrame(targetScreen.frame, display: false)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }

        isLogicallyOpen = true
        viewModel.motion.isInteractivePinching = false
        installMonitors()
        viewModel.requestSearchFocus()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.16 : 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1
        }

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.16)) {
                viewModel.motion.presentationProgress = 1
            }
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                viewModel.motion.presentationProgress = 1
            }
        }
    }

    func hide(animated: Bool = true) {
        hideTask?.cancel()
        hideTask = nil
        guard window?.isVisible == true || isLogicallyOpen else { return }

        isLogicallyOpen = false
        interactivePinchOpening = nil
        viewModel.draggingItemID = nil
        viewModel.motion.isInteractivePinching = false
        removeMonitors()

        if !animated {
            viewModel.motion.presentationProgress = 0
            window?.alphaValue = 0
            window?.orderOut(nil)
            endInteractiveActivity()
            return
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.14 : 0.20
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window?.animator().alphaValue = 0
        }

        if reduceMotion {
            withAnimation(.easeOut(duration: 0.14)) {
                viewModel.motion.presentationProgress = 0
            }
        } else {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.92)) {
                viewModel.motion.presentationProgress = 0
            }
        }

        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 230_000_000)
            guard !Task.isCancelled, let self, !self.isLogicallyOpen else { return }
            self.viewModel.requestCloseFolder(immediate: true)
            self.window?.orderOut(nil)
            self.endInteractiveActivity()
        }
    }

    func handleInteractivePinchChanged(ratio: CGFloat, velocity _: CGFloat) {
        if interactivePinchOpening == nil {
            lastPinchFrame = 0
            if !isLogicallyOpen && ratio < 0.97 {
                guard LauncherCoordinator.shared.isLaunchpadEnabled else { return }
                CommandPaletteWindowController.shared.hide()
                interactivePinchOpening = true
                hideTask?.cancel()
                hideTask = nil
                let targetScreen = activeScreen()
                refreshWallpaperBackdropIfNeeded(for: targetScreen)
                beginInteractiveActivity()
                let window = ensureWindow(for: targetScreen)
                if !window.isVisible {
                    viewModel.prepareForDisplay()
                    viewModel.motion.presentationProgress = 0
                    if window.frame != targetScreen.frame { window.setFrame(targetScreen.frame, display: false) }
                    NSApp.activate(ignoringOtherApps: true)
                    window.alphaValue = 0
                    window.makeKeyAndOrderFront(nil)
                }
                viewModel.motion.isInteractivePinching = true
            } else if isLogicallyOpen && ratio > 1.03 {
                interactivePinchOpening = false
                viewModel.motion.isInteractivePinching = true
            } else {
                return
            }
        }

        guard let opening = interactivePinchOpening else { return }
        let rawProgress: CGFloat
        if opening {
            rawProgress = (1.0 - ratio) / 0.34
        } else {
            rawProgress = 1.0 - (ratio - 1.0) / 0.34
        }
        let progress = min(1, max(0, rawProgress))
        latestPinchProgress = progress
        let now = ProcessInfo.processInfo.systemUptime
        let fps = max(60, window?.screen?.maximumFramesPerSecond ?? 60)
        guard progress != viewModel.motion.presentationProgress,
              now - lastPinchFrame >= 0.95 / Double(fps) || progress == 0 || progress == 1 else { return }
        lastPinchFrame = now
        viewModel.motion.presentationProgress = progress
        window?.alphaValue = progress
    }

    func handleInteractivePinchEnded(ratio _: CGFloat, velocity: CGFloat) {
        guard let opening = interactivePinchOpening else { return }
        interactivePinchOpening = nil
        viewModel.motion.isInteractivePinching = false

        let progress = latestPinchProgress
        if opening {
            let shouldOpen = progress > 0.32 || velocity < -0.75
            if shouldOpen {
                isLogicallyOpen = true
                installMonitors()
                viewModel.requestSearchFocus()
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.24
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window?.animator().alphaValue = 1
                }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    viewModel.motion.presentationProgress = 1
                }
            } else {
                hide(animated: true)
            }
        } else {
            let shouldClose = progress < 0.68 || velocity > 0.75
            if shouldClose {
                hide(animated: true)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.20
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window?.animator().alphaValue = 1
                }
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                    viewModel.motion.presentationProgress = 1
                }
            }
        }
    }

    private func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    private func ensureWindow(for screen: NSScreen) -> NSWindow {
        if let window {
            return window
        }
        let rootView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.16, alpha: 1.0).cgColor
        rootView.autoresizingMask = [.width, .height]

        let wallpaperLayer = CALayer()
        wallpaperLayer.frame = rootView.bounds
        wallpaperLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        wallpaperLayer.contentsGravity = .resizeAspectFill
        wallpaperLayer.masksToBounds = true
        if let cachedWallpaperCGImage {
            wallpaperLayer.contents = cachedWallpaperCGImage
        }
        rootView.layer?.addSublayer(wallpaperLayer)

        let hostingView = NSHostingView(rootView: LaunchpadView(viewModel: viewModel))
        hostingView.frame = rootView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        rootView.addSubview(hostingView)

        let newWindow = LaunchpadOverlayWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        newWindow.level = .screenSaver
        newWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        newWindow.backgroundColor = .clear
        newWindow.isOpaque = false
        newWindow.hasShadow = false
        newWindow.contentView = rootView
        self.backdropLayer = wallpaperLayer
        self.window = newWindow
        return newWindow
    }

    private func installMonitors() {
        removeMonitors()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, textView.hasMarkedText() {
                return event
            }
            if self.viewModel.openedFolderID != nil,
               let _ = NSApp.keyWindow?.firstResponder as? NSTextView,
               event.keyCode != 53 {
                return event
            }
            switch event.keyCode {
            case 53: // Esc
                if self.viewModel.openedFolderID != nil {
                    self.viewModel.requestCloseFolder()
                } else if !self.viewModel.selectedIDs.isEmpty && self.viewModel.draggingItemID == nil {
                    self.viewModel.selectedIDs = []
                } else {
                    self.hide()
                }
                return nil
            case 123: // Left arrow
                self.viewModel.moveSelection(.left)
                return nil
            case 124: // Right arrow
                self.viewModel.moveSelection(.right)
                return nil
            case 125: // Down arrow
                self.viewModel.moveSelection(.down)
                return nil
            case 126: // Up arrow
                self.viewModel.moveSelection(.up)
                return nil
            case 36, 76: // Return / Enter
                if self.viewModel.activateSelectedItem() {
                    return nil
                }
                return event
            default:
                return event
            }
        }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            guard let self, self.isVisible,
                  self.viewModel.draggingItemID == nil else { return event }

            if event.type == .swipe {
                guard event.deltaX != 0, self.viewModel.searchQuery.isEmpty,
                      self.viewModel.pendingFolderSession == nil else { return event }
                let step = event.deltaX < 0 ? 1 : -1
                withAnimation(.easeOut(duration: 0.22)) {
                    if self.viewModel.openedFolderID != nil {
                        self.viewModel.setFolderPage(self.viewModel.folderCurrentPage + step)
                    } else {
                        self.viewModel.setPage(self.viewModel.currentPage + step)
                    }
                }
                return nil
            }

            if self.viewModel.openedFolderID != nil {
                guard self.viewModel.pendingFolderSession == nil,
                      self.viewModel.folderPageCount > 1 else { return nil }
                return self.handleFolderScrollEvent(event)
            }

            guard self.viewModel.searchQuery.isEmpty else { return event }

            let pageWidth = max(480, self.window?.frame.width ?? NSScreen.main?.frame.width ?? 1440)

            // 触控板连续手势：拖动期间零动画非线性阻尼偏移，松手时结合速度与位移吸附翻页
            if event.phase != [] || event.momentumPhase != [] {
                if event.phase == .began {
                    self.pagingPhysics.reset()
                    self.rawDragOffsetX = 0
                    self.viewModel.motion.isDraggingPage = true
                    self.viewModel.motion.pageOffsetX = 0
                }
                if event.phase == .changed || event.phase == .began {
                    let dx = event.scrollingDeltaX
                    guard abs(dx) >= abs(event.scrollingDeltaY) || self.rawDragOffsetX != 0 else { return event }
                    self.rawDragOffsetX += dx
                    self.pagingPhysics.recordScroll(deltaX: dx, timestamp: event.timestamp)
                    let dampedOffset = LaunchpadPagingPhysics.rubberBand(
                        rawOffset: self.rawDragOffsetX,
                        pageWidth: pageWidth,
                        isAtLeadingEdge: self.viewModel.currentPage == 0,
                        isAtTrailingEdge: self.viewModel.currentPage >= self.viewModel.pageCount - 1
                    )
                    self.viewModel.motion.pageOffsetX = dampedOffset
                    return nil
                }
                if event.phase == .ended || event.phase == .cancelled {
                    let velocityX = self.pagingPhysics.currentVelocity(at: event.timestamp)
                    let decision = LaunchpadPagingPhysics.resolveSettle(
                        currentPage: self.viewModel.currentPage,
                        pageCount: self.viewModel.pageCount,
                        offsetX: self.viewModel.motion.pageOffsetX,
                        velocityX: velocityX,
                        pageWidth: pageWidth
                    )
                    self.rawDragOffsetX = 0
                    self.viewModel.motion.isDraggingPage = false
                    self.viewModel.motion.pageSnapVelocity = decision.initialVelocity
                    withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 260, damping: 28, initialVelocity: decision.initialVelocity)) {
                        self.viewModel.setPage(decision.targetPage)
                        self.viewModel.motion.pageOffsetX = 0
                    }
                    return nil
                }
                if event.momentumPhase != [] {
                    return nil
                }
            }

            // 离散鼠标滚轮翻页
            let now = CFAbsoluteTimeGetCurrent()
            guard now - self.scrollCooldown > 0.30 else { return event }

            guard let delta = self.wheel.consume(dx: Self.horizontalDelta(event), dy: event.scrollingDeltaY,
                precise: event.hasPreciseScrollingDeltas, now: now) else { return nil }

            self.scrollCooldown = now
            self.rawDragOffsetX = 0
            self.viewModel.motion.isDraggingPage = false
            self.viewModel.motion.pageOffsetX = 0
            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                if delta < 0 {
                    self.viewModel.setPage(self.viewModel.currentPage + 1)
                } else {
                    self.viewModel.setPage(self.viewModel.currentPage - 1)
                }
            }
            return nil
        }

        // 点击其他屏幕或切换应用时自动关闭启动台
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let window = self.window, window.isVisible else { return }
                if !NSPointInRect(NSEvent.mouseLocation, window.frame) {
                    self.hide()
                }
            }
        }

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hide()
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }

    // 部分鼠标驱动只写入横向轴的行增量。
    private static func horizontalDelta(_ event: NSEvent) -> CGFloat {
        if event.scrollingDeltaX != 0 { return event.scrollingDeltaX }
        guard event.scrollingDeltaY == 0, let cg = event.cgEvent else { return 0 }
        let points = cg.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
        if points != 0 { return CGFloat(points) }
        let lines = cg.getDoubleValueField(.scrollWheelEventDeltaAxis2)
        return lines == 0 ? event.deltaX : CGFloat(lines * 16)
    }

    private func handleFolderScrollEvent(_ event: NSEvent) -> NSEvent? {
        let pageWidth: CGFloat = LaunchpadFolderOverlayView.cardWidth

        if event.phase != [] || event.momentumPhase != [] {
            if event.phase == .began {
                folderPagingPhysics.reset()
                folderRawDragOffsetX = 0
                viewModel.motion.folderPaging.isDraggingPage = true
                viewModel.motion.folderPaging.pageOffsetX = 0
            }
            if event.phase == .changed || event.phase == .began {
                let dx = event.scrollingDeltaX
                guard abs(dx) >= abs(event.scrollingDeltaY) || folderRawDragOffsetX != 0 else { return nil }
                folderRawDragOffsetX += dx
                folderPagingPhysics.recordScroll(deltaX: dx, timestamp: event.timestamp)
                viewModel.motion.folderPaging.pageOffsetX = LaunchpadPagingPhysics.rubberBand(
                    rawOffset: folderRawDragOffsetX,
                    pageWidth: pageWidth,
                    isAtLeadingEdge: viewModel.folderCurrentPage == 0,
                    isAtTrailingEdge: viewModel.folderCurrentPage >= viewModel.folderPageCount - 1
                )
                return nil
            }
            if event.phase == .ended || event.phase == .cancelled {
                let velocityX = folderPagingPhysics.currentVelocity(at: event.timestamp)
                let decision = LaunchpadPagingPhysics.resolveSettle(
                    currentPage: viewModel.folderCurrentPage,
                    pageCount: viewModel.folderPageCount,
                    offsetX: viewModel.motion.folderPaging.pageOffsetX,
                    velocityX: velocityX,
                    pageWidth: pageWidth
                )
                folderRawDragOffsetX = 0
                viewModel.motion.folderPaging.isDraggingPage = false
                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 260, damping: 28, initialVelocity: decision.initialVelocity)) {
                    viewModel.setFolderPage(decision.targetPage)
                    viewModel.motion.folderPaging.pageOffsetX = 0
                }
                return nil
            }
            if event.momentumPhase != [] {
                return nil
            }
        }

        let now = CFAbsoluteTimeGetCurrent()
        guard now - scrollCooldown > 0.30 else { return nil }

        guard let delta = folderWheel.consume(dx: Self.horizontalDelta(event), dy: event.scrollingDeltaY,
            precise: event.hasPreciseScrollingDeltas, now: now) else { return nil }

        scrollCooldown = now
        folderRawDragOffsetX = 0
        viewModel.motion.folderPaging.isDraggingPage = false
        viewModel.motion.folderPaging.pageOffsetX = 0
        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
            if delta < 0 {
                viewModel.setFolderPage(viewModel.folderCurrentPage + 1)
            } else {
                viewModel.setFolderPage(viewModel.folderCurrentPage - 1)
            }
        }
        return nil
    }

    private func beginInteractiveActivity() {
        guard interactiveActivity == nil else { return }
        interactiveActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInteractive, .latencyCritical],
            reason: "Launchpad interactive presentation"
        )
    }

    private func endInteractiveActivity() {
        guard let activity = interactiveActivity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        interactiveActivity = nil
    }

    private func refreshWallpaperBackdropIfNeeded(for screen: NSScreen) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        wallpaperTask?.cancel()
        wallpaperTask = Task { @MainActor [weak self] in
            let modifiedAt = await Task.detached(priority: .utility) {
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            }.value
            guard !Task.isCancelled, let self else { return }
            let key = LaunchpadWallpaperCacheKey(path: url.path, modifiedAt: modifiedAt)
            if self.cachedWallpaperKey == key, let cached = self.cachedWallpaperCGImage {
                if self.backdropLayer?.contents == nil { self.backdropLayer?.contents = cached }
                return
            }
            let blurred = await Task.detached(priority: .userInitiated) {
                Self.makeBlurredWallpaper(from: url)
            }.value
            guard !Task.isCancelled, let blurred else { return }
            self.cachedWallpaperKey = key
            self.cachedWallpaperCGImage = blurred
            self.backdropLayer?.contents = blurred
        }
    }

    nonisolated private static func makeBlurredWallpaper(from url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: 640,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }

        let inputImage = CIImage(cgImage: thumbnail)
        let extent = inputImage.extent
        let blurred = inputImage
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 26)
            .cropped(to: extent)
        return blurCIContext.createCGImage(blurred, from: extent)
    }
}
