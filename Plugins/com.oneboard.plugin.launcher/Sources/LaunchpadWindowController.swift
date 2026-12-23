import AppKit
import CoreImage
import ImageIO
import SwiftUI

private final class LaunchpadOverlayWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct LaunchpadWallpaperCacheKey: Equatable {
    let path: String
    let modifiedAt: Date?
}

/// 全屏启动台窗口控制器：缓存静态模糊壁纸替代全屏实时毛玻璃，并提升交互期间 QoS 优先级。
@MainActor
final class LaunchpadWindowController {
    private static var instance: LaunchpadWindowController?
    static var shared: LaunchpadWindowController {
        if let instance { return instance }
        let controller = LaunchpadWindowController()
        instance = controller
        return controller
    }

    static func hideIfLoaded() { instance?.hide(animated: false) }
    static func releaseIfLoaded() { instance?.releaseHiddenWindow() }

    private var expiry: Timer?
    private var pressure: DispatchSourceMemoryPressure?

    func prepareHiddenWindow() {
        guard window == nil, !isLogicallyOpen, interactivePinchOpening == nil else { return }
        let screen = activeScreen()
        refreshWallpaperBackdropIfNeeded(for: screen)
        let hidden = ensureWindow(for: screen)
        hidden.contentView?.layoutSubtreeIfNeeded()
        scheduleRelease()
    }

    private func scheduleRelease() {
        if !viewModel.searchQuery.isEmpty { viewModel.searchQuery = "" }
        expiry?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.trimHiddenWindow() }
        }
        timer.tolerance = 10
        expiry = timer
        if pressure == nil {
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.releaseHiddenWindow() }
            }
            pressure = source
            source.resume()
        }
    }

    private func trimHiddenWindow() {
        guard !isLogicallyOpen, interactivePinchOpening == nil, window?.isVisible == false else { return }
        guard TrackpadPinchMonitor.shared.isMonitoring else { releaseHiddenWindow(); return }
        expiry = nil
        viewModel.fileService = nil
        viewModel.providers = nil
        viewModel.appIndex.trimIdleIcons(keeping: viewModel.currentPageItems)
        // 相邻页的 SwiftUI 图块仍持有旧位图，隐藏时提交一次布局以解除这些引用。
        viewModel.objectWillChange.send()
        window?.contentView?.layoutSubtreeIfNeeded()
        CATransaction.flush()
    }

    private func releaseHiddenWindow() {
        guard !isLogicallyOpen, interactivePinchOpening == nil, window?.isVisible == false else { return }
        expiry?.invalidate()
        expiry = nil
        viewModel.appIndex.trimIdleIcons(keeping: [])
        pressure?.cancel()
        pressure = nil
        wallpaperTask?.cancel()
        wallpaperTask = nil
        backdropLayer = nil
        viewModel.fileService = nil
        viewModel.providers = nil
        window?.contentView = nil
        window = nil
        cachedWallpaperCGImage = nil
        cachedWallpaperKey = nil
    }

    private let viewModel = LaunchpadViewModel.shared
    private var window: NSWindow?
    private var previousApplication: NSRunningApplication?

    private func takeLaunchpadFocus(_ panel: NSWindow) {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication = app
        }
        NotificationCenter.default.post(name: .oneBoardWillActivateAuxiliaryWindow, object: nil)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func orderOutAndRestoreFocus() {
        let previous = previousApplication
        previousApplication = nil
        let ownedFocus = NSApp.isActive && window?.isKeyWindow == true
        window?.orderOut(nil)
        NotificationCenter.default.post(
            name: Notification.Name("OneBoardDidCloseAuxiliaryWindow"),
            object: nil,
            userInfo: ["restoreFocus": ownedFocus]
        )
        // A search result or an explicit app switch takes precedence over dismissal.
        guard ownedFocus, NSApp.isActive, let previous, !previous.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
              NSApp.keyWindow == nil || NSApp.keyWindow === window else { return }
        previous.activate(options: [])
    }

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
            window.alphaValue = 0
        }
        if window.frame != targetScreen.frame { window.setFrame(targetScreen.frame, display: false) }
        takeLaunchpadFocus(window)

        isLogicallyOpen = true
        viewModel.motion.isInteractivePinching = false
        installMonitors()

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
        viewModel.searchField?.endSearchEditing()
        viewModel.stopSearch()
        viewModel.sortTask?.cancel()
        if viewModel.dialog != nil { viewModel.cancelDialog() }
        interactivePinchOpening = nil
        viewModel.draggingItemID = nil
        viewModel.motion.isInteractivePinching = false
        removeMonitors()

        if !animated {
            viewModel.motion.presentationProgress = 0
            window?.alphaValue = 0
            orderOutAndRestoreFocus()
            endInteractiveActivity()
            scheduleRelease()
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
            self.orderOutAndRestoreFocus()
            self.endInteractiveActivity()
            self.scheduleRelease()
        }
    }

    func handleInteractivePinchChanged(ratio: CGFloat, velocity _: CGFloat) {
        if interactivePinchOpening == nil {
            guard viewModel.dialog == nil else { return }
            lastPinchFrame = 0
            if !isLogicallyOpen && ratio < 0.97 {
                guard LauncherCoordinator.shared.isLaunchpadEnabled else { return }
                CommandPaletteWindowController.shared.hide()
                interactivePinchOpening = true
                hideTask?.cancel()
                hideTask = nil
                let targetScreen = activeScreen()
                if cachedWallpaperCGImage == nil || window?.screen != targetScreen {
                    refreshWallpaperBackdropIfNeeded(for: targetScreen)
                }
                beginInteractiveActivity()
                let window = ensureWindow(for: targetScreen)
                if !window.isVisible {
                    viewModel.prepareForDisplay()
                    viewModel.motion.presentationProgress = 0
                    if window.frame != targetScreen.frame { window.setFrame(targetScreen.frame, display: false) }
                    // 跟手阶段只显示浮层，松手确认打开后再接收键盘焦点。
                    window.alphaValue = 0
                    window.orderFrontRegardless()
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
                if let window { takeLaunchpadFocus(window) }
                if cachedWallpaperCGImage != nil { refreshWallpaperBackdropIfNeeded(for: activeScreen()) }
                installMonitors()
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
            if let layer = backdropLayer, layer.bounds.size != screen.frame.size { layer.frame = CGRect(origin: .zero, size: screen.frame.size) }
            updateGradient()
            return window
        }
        let rootView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor(calibratedRed: 0.05, green: 0.08, blue: 0.16, alpha: 1.0).cgColor
        rootView.autoresizingMask = [.width, .height]

        let wallpaperLayer = CAGradientLayer()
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
        newWindow.hidesOnDeactivate = false
        newWindow.becomesKeyOnlyIfNeeded = false
        newWindow.level = .screenSaver
        newWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        newWindow.backgroundColor = .clear
        newWindow.isOpaque = false
        newWindow.hasShadow = false
        newWindow.contentView = rootView
        self.backdropLayer = wallpaperLayer
        updateGradient()
        self.window = newWindow
        return newWindow
    }

    private func installMonitors() {
        removeMonitors()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.isVisible else { return event }
            guard self.window?.isKeyWindow == true || event.window === self.window else { return event }
            if self.viewModel.dialog != nil {
                if event.keyCode == 53 { self.viewModel.cancelDialog(); return nil }
                return event
            }
            let model = self.viewModel
            let field = model.searchField
            let editor = self.window?.firstResponder as? NSTextView
            if let editor, editor.hasMarkedText() || editor !== field?.currentEditor() { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == .command || (flags.isEmpty && editor == nil),
               let chars = event.charactersIgnoringModifiers, let number = Int(chars),
               !event.isARepeat, model.activateNumber(number) { return nil }
            if editor != nil {
                if event.keyCode == 125 && flags.isEmpty {
                    field?.endSearchEditing()
                    return nil
                }
                if ![53, 36, 76].contains(event.keyCode) { return event }
            }
            switch event.keyCode {
            case 53: // Esc
                if self.viewModel.openedFolderID != nil {
                    self.viewModel.requestCloseFolder()
                } else if !model.searchQuery.isEmpty || editor != nil {
                    field?.endSearchEditing()
                    model.searchQuery = ""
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
                if model.openedFolderID == nil, flags.isDisjoint(with: [.command, .control]),
                   let char = event.characters?.first, char.isLetter || char.isNumber || char.isPunctuation,
                   field?.beginSearch(with: event) == true { return nil }
                return event
            }
        }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            guard let self, self.isVisible,
                  self.viewModel.draggingItemID == nil else { return event }

            if self.viewModel.dialog != nil || (self.viewModel.listMode && self.viewModel.activeFolder == nil) { return event }
            if event.type == .swipe {
                guard event.deltaX != 0, self.viewModel.searchQuery.isEmpty,
                      self.viewModel.pendingFolderSession == nil else { return event }
                let step = event.deltaX < 0 ? 1 : -1
                if self.viewModel.openedFolderID != nil {
                    withAnimation(.easeOut(duration: 0.22)) {
                        self.viewModel.setFolderPage(self.viewModel.folderCurrentPage + step)
                    }
                } else {
                    self.viewModel.settlePage(self.viewModel.currentPage + step, animation: .easeOut(duration: 0.22))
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
                    self.viewModel.finishPaging()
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
                    self.viewModel.settlePage(event.phase == .cancelled ? self.viewModel.currentPage : decision.targetPage,
                        animation: .interpolatingSpring(mass: 1, stiffness: 260, damping: 28, initialVelocity: decision.initialVelocity))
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
            self.viewModel.settlePage(self.viewModel.currentPage + (delta < 0 ? 1 : -1),
                animation: .spring(response: 0.30, dampingFraction: 0.88))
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

        resignObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return }
            MainActor.assumeIsolated { self?.hide() }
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
            NSWorkspace.shared.notificationCenter.removeObserver(resignObserver)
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
        expiry?.invalidate()
        expiry = nil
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
        backdropLayer?.sublayers?.forEach { $0.removeAllAnimations() }
    }

    func wallpaperChanged() {
        cachedWallpaperKey = nil
        cachedWallpaperCGImage = nil
        backdropLayer?.contents = nil
        updateGradient()
        refreshWallpaperBackdropIfNeeded(for: window?.screen ?? activeScreen())
    }

    private func updateGradient() {
        guard let layer = backdropLayer as? CAGradientLayer else { return }
        LaunchpadLight.apply(viewModel.wallpaper, to: layer,
                             animated: interactiveActivity != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func refreshWallpaperBackdropIfNeeded(for screen: NSScreen) {
        wallpaperTask?.cancel()
        let choice = viewModel.wallpaper
        guard choice.isEmpty || choice.hasPrefix("/") else { return }
        guard let url = choice.isEmpty ? NSWorkspace.shared.desktopImageURL(for: screen) : URL(fileURLWithPath: choice) else { return }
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
            guard !Task.isCancelled else { return }
            guard let blurred else {
                if !choice.isEmpty {
                    self.viewModel.wallpaper = ""
                    self.viewModel.dialog = .message(L10n.tr("无法读取图片，已恢复桌面壁纸"))
                }
                return
            }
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
