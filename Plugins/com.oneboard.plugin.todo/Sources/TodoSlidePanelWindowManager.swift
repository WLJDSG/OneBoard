import AppKit
import SwiftUI

private final class TodoSlidePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 待办浮动面板窗口管理器（快捷键切换 + 可固定）
@MainActor
final class TodoSlidePanelWindowManager: NSObject {
    static let shared = TodoSlidePanelWindowManager()
    static let panelSize = CGSize(width: 380, height: 600)

    private var triggerPanel: NSPanel?
    private var slidePanel: NSPanel?
    private var slidePanelTrackingView: SlidePanelTrackingHostingView<TodoSlidePanelView>?
    private var retractTimer: Timer?
    private var isEditing: Bool = false
    private var isPinned: Bool = false
    private var retractSuppressUntil: Date = .distantPast
    private var previousExternalApplication: NSRunningApplication?
    private var localKeyMonitor: Any?
    private var presentationGeneration: UInt64 = 0
    var shouldSuppressRetract: Bool = false

    /// 是否正在显示
    var isVisible: Bool { slidePanel?.isVisible ?? false }
    var pinned: Bool { isPinned }

    override private init() { super.init() }

    // MARK: - 启动触发区域

    func setupTriggerZone() {
        triggerPanel?.close()
        triggerPanel = nil
    }

    // MARK: - 显示/隐藏

    func show() {
        if let slidePanel, slidePanel.isVisible {
            PluginAuxiliaryWindowFocus.beginPresentation(
                window: slidePanel,
                role: isPinned ? .referenceFloating : .transientPopover,
                activateApp: true
            )
            return
        }
        presentationGeneration &+= 1

        let panelSize = Self.panelSize

        // 使用自定义 hosting view 处理鼠标跟踪
        let trackingHostingView = SlidePanelTrackingHostingView(
            rootView: TodoSlidePanelView(),
            onMouseEntered: { [weak self] in
                self?.retractTimer?.invalidate()
                self?.retractTimer = nil
            },
            onMouseExited: { [weak self] in
                guard self?.isPinned == false, self?.shouldSuppressRetract == false else { return }
                self?.scheduleRetract()
            }
        )
        trackingHostingView.wantsLayer = true
        slidePanelTrackingView = trackingHostingView

        let panel = TodoSlidePanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.contentView = trackingHostingView
        panel.isMovableByWindowBackground = true

        FloatingWindowManager.positionAtTopRight(panel, offset: 28)

        // 动画：从右侧轻微滑入
        let finalOrigin = panel.frame.origin
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let startX = finalOrigin.x + (reduceMotion ? 0 : 12)
        panel.setFrameOrigin(NSPoint(x: startX, y: finalOrigin.y))

        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        slidePanel = panel
        let role: PluginWindowRole = isPinned ? .referenceFloating : .transientPopover
        PluginAuxiliaryWindowFocus.registerWindow(
            panel,
            role: role,
            windowID: "TodoSlidePanel",
            dismissHandler: { [weak self] in
                guard self?.isPinned == false else { return }
                self?.hide(restoreFocus: false)
            }
        )
        PluginAuxiliaryWindowFocus.beginPresentation(window: panel, role: role, activateApp: true)

        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let panel = self.slidePanel, event.window === panel, event.keyCode == 53 else { return event }
                if let inputClient = panel.firstResponder as? NSTextInputClient, inputClient.hasMarkedText() {
                    return event
                }
                self.hide(restoreFocus: true)
                return nil
            }
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = InterfaceMotion.panelDuration(presenting: true, reduceMotion: reduceMotion)
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.05, 0.7, 0.1, 1)
            panel.animator().setFrameOrigin(finalOrigin)
        }

        retractTimer?.invalidate()
        retractTimer = nil
    }

    func hide(restoreFocus: Bool = true) {
        guard let panel = slidePanel else { return }
        presentationGeneration &+= 1
        let expectedGeneration = presentationGeneration
        retractTimer?.invalidate()
        retractTimer = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let finalX = panel.frame.origin.x + (reduceMotion ? 0 : 12)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = InterfaceMotion.panelDuration(presenting: false, reduceMotion: reduceMotion)
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.8, 0.15)
            panel.animator().setFrameOrigin(NSPoint(x: finalX, y: panel.frame.origin.y))
        }) { [weak self] in
            Task { @MainActor in
                guard let self, self.presentationGeneration == expectedGeneration else { return }
                let previous = self.previousExternalApplication
                self.previousExternalApplication = nil
                panel.close()
                if self.slidePanel === panel {
                    self.slidePanel = nil
                    self.slidePanelTrackingView = nil
                }
                self.isPinned = false
                self.isEditing = false
                self.retractSuppressUntil = .distantPast
                self.shouldSuppressRetract = false
                PluginAuxiliaryWindowFocus.endPresentation(window: panel, restoreFocus: restoreFocus, previous: previous)
                PluginAuxiliaryWindowFocus.unregisterWindow(panel)
            }
        }
    }

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    // MARK: - 自动收起

    func scheduleRetract(pointerLocation: NSPoint = NSEvent.mouseLocation) {
        guard !isPinned, !shouldSuppressRetract, let panel = slidePanel, !panel.frame.contains(pointerLocation) else { return }
        // 提交后仍安排一次收起；不能在保护期内直接返回而丢失鼠标离开的事件。
        retractTimer?.invalidate()
        let delay = UserDefaults.standard.double(forKey: Constants.UserDefaultsKeys.todoAutoRetractDelay)
        let seconds = max(delay > 0 ? delay : 1.0, retractSuppressUntil.timeIntervalSinceNow)
        retractTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isEditing else { return }
                self.hide()
            }
        }
    }

    /// 在指定秒数内抑制自动收起（用于提交待办后让用户看到结果）
    func suppressRetract(for seconds: TimeInterval = 3.0) {
        retractSuppressUntil = Date().addingTimeInterval(seconds)
    }

    // MARK: - 编辑状态

    func setEditing(_ editing: Bool) {
        isEditing = editing
        if !editing, !isPinned {
            scheduleRetract()
        }
    }

    func setPinned(_ pinned: Bool) {
        isPinned = pinned
        if let slidePanel {
            PluginAuxiliaryWindowFocus.updateWindowRole(slidePanel, role: pinned ? .referenceFloating : .transientPopover)
        }
        if pinned {
            retractTimer?.invalidate()
            retractTimer = nil
        } else if isVisible {
            scheduleRetract()
        }
    }

    func focusForEditing() {
        retractTimer?.invalidate()
        retractTimer = nil
        if let slidePanel {
            PluginAuxiliaryWindowFocus.beginPresentation(
                window: slidePanel,
                role: isPinned ? .referenceFloating : .transientPopover,
                activateApp: true
            )
        }
    }
}

// MARK: - 滑动面板鼠标跟踪视图

private final class SlidePanelTrackingHostingView<Content: View>: NSHostingView<Content> {
    private var trackingArea: NSTrackingArea?
    private var onMouseEntered: (() -> Void)?
    private var onMouseExited: (() -> Void)?

    @MainActor required init(rootView: Content) {
        super.init(rootView: rootView)
    }

    convenience init(
        rootView: Content,
        onMouseEntered: @escaping () -> Void,
        onMouseExited: @escaping () -> Void
    ) {
        self.init(rootView: rootView)
        self.onMouseEntered = onMouseEntered
        self.onMouseExited = onMouseExited
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingArea { removeTrackingArea(old) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }
}

// MARK: - 触发区域追踪视图

private final class TriggerTrackingView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingArea { removeTrackingArea(old) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }
}
