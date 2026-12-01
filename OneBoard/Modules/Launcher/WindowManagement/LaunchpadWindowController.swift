import AppKit
import SwiftUI

private final class LaunchpadOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 全屏启动台窗口控制器：仅覆盖当前鼠标所在屏幕，使用黑色磨砂半透明玻璃效果。
@MainActor
final class LaunchpadWindowController {
    static let shared = LaunchpadWindowController()

    private let viewModel = LaunchpadViewModel.shared
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var globalMouseMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var scrollCooldown: TimeInterval = 0
    private var hideTask: Task<Void, Never>?
    private var isLogicallyOpen = false
    private var interactivePinchOpening: Bool?
    private var pagingPhysics = LaunchpadPagingPhysics()
    private var rawDragOffsetX: CGFloat = 0

    var isVisible: Bool {
        isLogicallyOpen && (window?.isVisible == true)
    }

    private init() {
        viewModel.onDismiss = { [weak self] in
            self?.hide()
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
        let window = ensureWindow(for: targetScreen)
        let wasVisible = window.isVisible
        if !wasVisible {
            viewModel.prepareForDisplay()
            viewModel.motion.presentationProgress = 0
            window.setFrame(targetScreen.frame, display: true)
            NSApp.activate(ignoringOtherApps: true)
            window.alphaValue = 1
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

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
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
            window?.orderOut(nil)
            return
        }

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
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
        }
    }

    func handleInteractivePinchChanged(ratio: CGFloat, velocity _: CGFloat) {
        if interactivePinchOpening == nil {
            if !isLogicallyOpen && ratio < 0.97 {
                guard LauncherCoordinator.shared.isLaunchpadEnabled else { return }
                CommandPaletteWindowController.shared.hide()
                interactivePinchOpening = true
                hideTask?.cancel()
                hideTask = nil
                let targetScreen = activeScreen()
                let window = ensureWindow(for: targetScreen)
                if !window.isVisible {
                    viewModel.prepareForDisplay()
                    viewModel.motion.presentationProgress = 0
                    window.setFrame(targetScreen.frame, display: true)
                    NSApp.activate(ignoringOtherApps: true)
                    window.alphaValue = 1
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
        viewModel.motion.presentationProgress = min(1, max(0, rawProgress))
    }

    func handleInteractivePinchEnded(ratio _: CGFloat, velocity: CGFloat) {
        guard let opening = interactivePinchOpening else { return }
        interactivePinchOpening = nil
        viewModel.motion.isInteractivePinching = false

        let progress = viewModel.motion.presentationProgress
        if opening {
            let shouldOpen = progress > 0.32 || velocity < -0.75
            if shouldOpen {
                isLogicallyOpen = true
                installMonitors()
                viewModel.requestSearchFocus()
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
        let hostingView = NSHostingView(rootView: LaunchpadView(viewModel: viewModel))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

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
        newWindow.contentView = hostingView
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
               let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
               event.keyCode != 53 {
                return event
            }
            switch event.keyCode {
            case 53: // Esc
                if self.viewModel.openedFolderID != nil {
                    self.viewModel.requestCloseFolder()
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

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self, self.isVisible,
                  self.viewModel.searchQuery.isEmpty,
                  self.viewModel.openedFolderID == nil else { return event }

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

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let delta = abs(dx) >= abs(dy) ? dx : dy
            guard abs(delta) > 16 else { return event }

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
}
