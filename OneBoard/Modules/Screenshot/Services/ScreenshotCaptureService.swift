import AppKit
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

private final class ScreenshotOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// 截图捕获服务 — 自定义全屏遮罩 + 框选区域
@MainActor
final class ScreenshotCaptureService: NSObject {

    private var overlayWindows: [NSWindow] = []
    private var overlayEventManagers: [OverlayEventManager] = []

    /// 捕获屏幕截图（静默全屏截图 → 自定义遮罩框选）
    func captureRegion() async -> ScreenshotResult? {
        // 每块显示器独立截图，避免混合 Retina/非 Retina 像素后按主屏尺寸误裁。
        let windowFrames = ScreenshotWindowCandidate.snapshot()
        async let pendingOutlineSource = ScreenshotWindowOutlineSource.make(windowFrames: windowFrames)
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
        guard !captures.isEmpty else {
            print("[Screenshot] 所有显示器截图均失败")
            return nil
        }

        ScreenshotColorSampler.shared.surfaces = captures.compactMap { ScreenshotColorSurface(image: $0.image, frame: $0.screen.frame) }
        // 每块显示器各放一个遮罩窗口；在哪块屏幕框选，就裁哪块屏幕的截图。
        let result: ScreenshotResult? = await withCheckedContinuation { continuation in
            DispatchQueue.main.async { [weak self] in
                guard let self else { continuation.resume(returning: nil); return }
                var didResume = false
                let finish: (ScreenshotResult?) -> Void = { [weak self] result in
                    guard !didResume else { return }
                    didResume = true
                    DispatchQueue.main.async {
                        self?.closeOverlay()
                        continuation.resume(returning: result)
                    }
                }

                for capture in captures {
                    let eventManager = OverlayEventManager()
                    let overlayView = ScreenshotOverlayContentView(
                        screenshot: capture.image,
                        eventManager: eventManager,
                        windowCandidates: ScreenshotWindowCandidate.localRects(windowFrames, screenFrame: capture.plan.screenFrame),
                        toolbarVisibleFrame: capture.screen.visibleFrame.offsetBy(dx: -capture.plan.screenFrame.minX, dy: -capture.plan.screenFrame.minY)
                    )
                    overlayView.outlineProvider = { rect in
                        await outlineSource?.outline(for: rect, screenFrame: capture.plan.screenFrame)
                    }
                    overlayView.onConfirm = { img, rect, action in
                        finish(ScreenshotResult(image: img, selectionRect: rect, action: action))
                    }
                    overlayView.onCancel = { finish(nil) }

                    let window = ScreenshotOverlayWindow(
                        contentRect: capture.plan.screenFrame,
                        styleMask: .borderless,
                        backing: .buffered,
                        defer: false
                    )
                    window.level = .screenSaver
                    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    window.isOpaque = true
                    window.backgroundColor = .black
                    window.hasShadow = false
                    window.acceptsMouseMovedEvents = true
                    window.isReleasedWhenClosed = false
                    overlayView.frame = NSRect(origin: .zero, size: capture.plan.screenFrame.size)
                    overlayView.autoresizingMask = [.width, .height]
                    window.contentView = overlayView
                    window.orderFrontRegardless()

                    self.overlayWindows.append(window)
                    self.overlayEventManagers.append(eventManager)
                }

                let mouseLocation = NSEvent.mouseLocation
                let activeWindow = self.overlayWindows.first { $0.frame.contains(mouseLocation) }
                    ?? self.overlayWindows.first
                NSApp.activate(ignoringOtherApps: true)
                activeWindow?.makeKeyAndOrderFront(nil)
                if let overlay = activeWindow?.contentView as? ScreenshotOverlayContentView {
                    activeWindow?.makeFirstResponder(overlay)
                    overlay.refreshPointerHover()
                }
            }
        }
        return result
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
        ScreenshotColorSampler.shared.surfaces = []
        overlayEventManagers.forEach { $0.cleanup() }
        overlayEventManagers.removeAll()
        overlayWindows.forEach { $0.close() }
        overlayWindows.removeAll()
    }

    /// `screencapture -D` 的编号与 `NSScreen.screens` 顺序一致：主屏为 1，其余屏幕依次递增。
    func captureDisplay(displayNumber: Int) async -> NSImage? {
        let tmpPath = NSTemporaryDirectory() + "oneboard_display_\(displayNumber)_\(UUID().uuidString).png"
        let exitCode = await Task.detached(priority: .userInitiated) {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-D", "\(displayNumber)", "-t", "png", tmpPath]
            do {
                try task.run()
            } catch {
                return Int32(-1)
            }
            task.waitUntilExit()
            return task.terminationStatus
        }.value
        defer { try? FileManager.default.removeItem(atPath: tmpPath) }
        guard exitCode == 0,
              let image = NSImage(contentsOf: URL(fileURLWithPath: tmpPath)) else {
            print("[Screenshot] 显示器 \(displayNumber) 截图失败, exitCode=\(exitCode)")
            return nil
        }
        print("[Screenshot] 显示器 \(displayNumber) 截图完成, pixelSize=\(AnnotationService.pixelSize(for: image))")
        return image
    }
}
