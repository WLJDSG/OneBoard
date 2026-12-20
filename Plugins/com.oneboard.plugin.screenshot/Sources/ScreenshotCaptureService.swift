import AppKit
import ScreenCaptureKit
import SwiftUI

struct ScreenshotDisplayCapturePlan: Equatable {
    let displayNumber: Int
    let screenFrame: CGRect

    static func make(screenFrames: [CGRect]) -> [ScreenshotDisplayCapturePlan] {
        screenFrames.enumerated().map { index, frame in
            ScreenshotDisplayCapturePlan(displayNumber: index + 1, screenFrame: frame)
        }
    }
}

/// 截图期间只接管键盘。创建时即指定非激活面板，避免微信等应用因失去前台而收起窗口。
final class ScreenshotOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    convenience init(screenFrame: CGRect) {
        self.init(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        animationBehavior = .none
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        level = NSWindow.Level(Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
    }
}

/// 截图捕获服务 — 自定义全屏遮罩 + 框选区域
@MainActor
final class ScreenshotCaptureService: NSObject {

    private var overlayWindows: [NSWindow] = []
    private var pointerMonitor: Any?
    private var overlayEventManagers: [OverlayEventManager] = []
    private var cancelSelection: (() -> Void)?
    private var generation = 0
    private var previousWindowsDismissed: ContinuousClock.Instant?

    /// 捕获屏幕截图（静默全屏截图 → 自定义遮罩框选）
    func captureRegion() async -> ScreenshotResult? {
        let started = ProcessInfo.processInfo.systemUptime
        let session = generation
        // 只在旧窗口需要退出合成时等待。快速连按不能让过期请求再次铺一层遮罩。
        if let dismissed = previousWindowsDismissed {
            try? await Task.sleep(until: dismissed.advanced(by: .milliseconds(80)), clock: .continuous)
        }
        guard session == generation, !Task.isCancelled else { return nil }
        // 每块显示器独立截图，避免混合 Retina/非 Retina 像素后按主屏尺寸误裁。
        let windowFrames = ScreenshotWindowCandidate.snapshot()
        async let pendingOutlineSource = ScreenshotWindowOutlineSource.make(targets: windowFrames)
        let screens = NSScreen.screens
        let plans = ScreenshotDisplayCapturePlan.make(screenFrames: screens.map(\.frame))
        let images = await Self.captureDisplays(plans: plans) { [self] plan in
            await captureDisplay(displayNumber: plan.displayNumber)
        }
        let captures = zip(zip(screens, plans), images).compactMap { pair, image -> (screen: NSScreen, plan: ScreenshotDisplayCapturePlan, image: NSImage)? in
            guard let image else { return nil }
            return (pair.0, pair.1, image)
        }
        // 所有捕获都完成后才激活遮罩，保留临时菜单的真实轮廓。
        let outlineSource = await pendingOutlineSource
        guard generation == session, !Task.isCancelled else { return nil }
        guard !captures.isEmpty else {
            AppLogger.screenshot.error("[Screenshot] 所有显示器截图均失败")
            return nil
        }

        ScreenshotColorSampler.shared.surfaces = captures.compactMap { ScreenshotColorSurface(image: $0.image, frame: $0.screen.frame) }
        // 每块显示器各放一个遮罩窗口；在哪块屏幕框选，就裁哪块屏幕的截图。
        let result: ScreenshotResult? = await withCheckedContinuation { continuation in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == session else { continuation.resume(returning: nil); return }
                var didResume = false
                let finish: (ScreenshotResult?) -> Void = { [weak self] result in
                    guard !didResume else { return }
                    didResume = true
                    DispatchQueue.main.async {
                        if self?.generation == session { self?.closeOverlay() }
                        continuation.resume(returning: result)
                    }
                }

                self.cancelSelection = { finish(nil) }
                for capture in captures {
                    let eventManager = OverlayEventManager()
                    let overlayView = ScreenshotOverlayContentView(
                        screenshot: capture.image,
                        eventManager: eventManager,
                        windowTargets: ScreenshotWindowCandidate.localTargets(windowFrames, screenFrame: capture.plan.screenFrame, includeScreenFallback: true),
                        toolbarVisibleFrame: capture.screen.visibleFrame.offsetBy(dx: -capture.plan.screenFrame.minX, dy: -capture.plan.screenFrame.minY),
                        precomputedOutlines: outlineSource?.cachedOutlines(for: capture.plan.screenFrame) ?? [:]
                    )
                    overlayView.onPointerRefresh = { [weak self] in self?.refreshPointer() }
                    overlayView.outlineProvider = { target in
                        await outlineSource?.outline(for: target, screenFrame: capture.plan.screenFrame)
                    }
                    overlayView.onConfirmPayload = { img, rect, action, baseImg, layers in
                        finish(ScreenshotResult(
                            image: img,
                            selectionRect: rect,
                            action: action,
                            baseImage: baseImg,
                            layers: layers,
                            displaySize: rect.size
                        ))
                    }
                    overlayView.onCancel = { finish(nil) }

                    let window = ScreenshotOverlayPanel(screenFrame: capture.plan.screenFrame)
                    overlayView.frame = NSRect(origin: .zero, size: capture.plan.screenFrame.size)
                    overlayView.autoresizingMask = [.width, .height]
                    window.contentView = overlayView
                    self.overlayWindows.append(window)
                    self.overlayEventManagers.append(eventManager)
                }

                self.pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                    self?.refreshPointer()
                    return event
                }
                Self.presentOverlays(self.overlayWindows, at: NSEvent.mouseLocation)
                let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                AppLogger.screenshot.info("[Screenshot] 捕获至遮罩显示 \(ms, privacy: .public) ms")
            }
        }
        return result
    }

    static func presentOverlays(_ windows: [NSWindow], at point: CGPoint) {
        let activeWindow = pointerWindow(at: point, in: windows) ?? windows.first
        // 用同一个鼠标位置准备各屏首帧。面板可见时已经包含背景、窗口轮廓和放大镜。
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            for window in windows {
                guard let view = window.contentView as? ScreenshotOverlayContentView else { continue }
                view.layoutSubtreeIfNeeded()
                let local = window === activeWindow ? view.convert(window.convertPoint(fromScreen: point), from: nil) : nil
                view.updatePointer(at: local)
                view.displayIfNeeded()
            }
            windows.forEach { $0.orderFrontRegardless() }
            activeWindow?.makeKey()
            if let overlay = activeWindow?.contentView as? ScreenshotOverlayContentView {
                activeWindow?.makeFirstResponder(overlay)
            }
        }
    }

    private static func pointerWindow(at point: CGPoint, in windows: [NSWindow]) -> NSWindow? {
        // 先按半开区间确定拼接屏幕的唯一归属，再兼容最外侧边缘。
        windows.first { $0.frame.contains(point) }
            ?? windows.first { ScreenshotWindowCandidate.containsInclusive($0.frame, point: point) }
    }

    private func refreshPointer() {
        Self.routePointer(at: NSEvent.mouseLocation, windows: overlayWindows)
    }

    /// 一次更新整个会话，不能依赖不同屏幕的 entered/exited 事件到达顺序。
    static func routePointer(at point: CGPoint, windows: [NSWindow]) {
        let activeWindow = pointerWindow(at: point, in: windows)
        let views = windows.compactMap { $0.contentView as? ScreenshotOverlayContentView }
        let isDragging = views.contains { $0.isPointerPressed }
        let hasSelection = views.contains { $0.hasCompletedSelection }
        let anyActiveOrSelected = isDragging || hasSelection
        for window in windows {
            guard let view = window.contentView as? ScreenshotOverlayContentView else { continue }
            if view.suppressesHint != anyActiveOrSelected {
                view.suppressesHint = anyActiveOrSelected
                view.needsDisplay = true
            }
            if window === activeWindow {
                let local = view.convert(window.convertPoint(fromScreen: point), from: nil)
                if hasSelection {
                    // 框选完成只跟踪调整指针，不能重新预选窗口或唤起放大镜。
                    if view.hasCompletedSelection { view.updateSelectionCursor(at: local) }
                    else { view.updatePointer(at: nil); NSCursor.arrow.set() }
                } else {
                    view.updatePointer(at: local, allowsHover: !isDragging)
                    if !isDragging && !window.isKeyWindow { window.makeKey(); window.makeFirstResponder(view) }
                }
            } else {
                view.updatePointer(at: nil)
            }
        }
        if activeWindow == nil { NSCursor.arrow.set() }
    }

    /// 同时启动各屏捕获，并按屏幕顺序收集结果；失败不能改变屏幕与位图的对应关系。
    static func captureDisplays(
        plans: [ScreenshotDisplayCapturePlan],
        capture: @escaping @MainActor (ScreenshotDisplayCapturePlan) async -> NSImage?
    ) async -> [NSImage?] {
        let tasks = plans.map { plan in Task { @MainActor in await capture(plan) } }
        var images: [NSImage?] = []
        for task in tasks { images.append(await task.value) }
        return images
    }

    /// 标注阶段仍复用原框选遮罩；完成或取消整个截图会话时统一关闭。
    func closeOverlay() {
        if NSApp.windows.contains(where: { $0.isVisible }) {
            previousWindowsDismissed = .now
        }
        generation &+= 1
        cancelSelection?()
        cancelSelection = nil
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
        overlayWindows.forEach { ($0.contentView as? ScreenshotOverlayContentView)?.onPointerRefresh = nil }
        ScreenshotColorSampler.shared.surfaces = []
        overlayEventManagers.forEach { $0.cleanup() }
        overlayEventManagers.removeAll()
        overlayWindows.forEach { window in
            if let overlay = window.contentView as? ScreenshotOverlayContentView { overlay.closeOverlayWindow() }
            else { window.close() }
        }
        overlayWindows.removeAll()
    }

    /// `screencapture -D` 的编号与 `NSScreen.screens` 顺序一致：主屏为 1，其余屏幕依次递增。
    func captureDisplay(displayNumber: Int) async -> NSImage? {
        #if ONEBOARD_MAC_APP_STORE
        let screens = NSScreen.screens
        guard displayNumber > 0, displayNumber <= screens.count,
              let id = screens[displayNumber - 1].deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == id }),
              !Task.isCancelled else { return nil }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = Int((filter.contentRect.width * CGFloat(filter.pointPixelScale)).rounded())
        configuration.height = Int((filter.contentRect.height * CGFloat(filter.pointPixelScale)).rounded())
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
              !Task.isCancelled else { return nil }
        return NSImage(cgImage: image, size: screens[displayNumber - 1].frame.size)
        #else
        let tmpPath = NSTemporaryDirectory() + "oneboard_display_\(displayNumber)_\(UUID().uuidString).png"
        let (exitCode, data) = await Task.detached(priority: .userInitiated) { () -> (Int32, Data?) in
            let url = URL(fileURLWithPath: tmpPath)
            defer { try? FileManager.default.removeItem(at: url) }
            let result = ProcessRunner.run(executablePath: "/usr/sbin/screencapture",
                                           arguments: ["-x", "-D", "\(displayNumber)", "-t", "png", tmpPath],
                                           timeout: 10)
            guard result.exitCode == 0 else { return (result.exitCode, nil) }
            return (0, try? Data(contentsOf: url, options: .mappedIfSafe))
        }.value
        guard let data, let image = NSImage(data: data) else {
            AppLogger.screenshot.error("[Screenshot] 显示器 \(displayNumber) 截图失败, exitCode=\(exitCode)")
            return nil
        }
        AppLogger.screenshot.info("[Screenshot] 显示器 \(displayNumber) 截图完成, pixelSize=\(NSStringFromSize(AnnotationService.pixelSize(for: image)))")
        return image
        #endif
    }
}
