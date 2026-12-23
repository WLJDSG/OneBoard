import AppKit
import SwiftUI

// MARK: - 系统设置右下角贴靠定位

@MainActor
private enum PermissionGuideWindowAnchor {
    /// 优先返回贴靠「系统设置」窗口右下角内部（14pt 内边距）的坐标；若窗口尚未出现返回 nil。
    static func settingsWindowOrigin(for panelSize: CGSize) -> NSPoint? {
        settingsWindowAnchor(for: panelSize)?.origin
    }

    static func settingsWindowAnchor(for panelSize: CGSize) -> (origin: NSPoint, windowNumber: Int)? {
        guard let target = systemSettingsWindowFrame() else { return nil }
        let settingsFrame = target.frame
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(settingsFrame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? settingsFrame
        let desiredX = settingsFrame.maxX - panelSize.width - 14
        let desiredY = settingsFrame.minY + 14
        let clampedX = min(max(desiredX, visible.minX + 12), visible.maxX - panelSize.width - 12)
        let clampedY = min(max(desiredY, visible.minY + 12), visible.maxY - panelSize.height - 12)
        return (NSPoint(x: clampedX, y: clampedY), target.windowNumber)
    }

    static func isSystemSettingsRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty
    }

    static func isSystemSettingsFrontmost() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
    }

    static func fallbackScreenOrigin(for panelSize: CGSize) -> NSPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: visible.maxX - panelSize.width - 28,
            y: visible.minY + 28
        )
    }

    static func origin(for panelSize: CGSize) -> NSPoint {
        settingsWindowOrigin(for: panelSize) ?? fallbackScreenOrigin(for: panelSize)
    }

    private static func systemSettingsWindowFrame() -> (frame: NSRect, windowNumber: Int)? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
        if !running.isEmpty, running.allSatisfy(\.isHidden) {
            return nil
        }
        let targetPIDs = Set(running.map(\.processIdentifier))
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height
            ?? NSScreen.main?.frame.height
            ?? 900

        var bestFrame: NSRect?
        var bestWindowNumber: Int = 0
        var bestArea: CGFloat = 0

        for info in windowList {
            let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let ownerName = info[kCGWindowOwnerName as String] as? String
            let matchesPID = pid.map { targetPIDs.contains($0) } ?? false
            let matchesName = ownerName == "System Settings" || ownerName == "系统设置" || ownerName == "System Preferences"
            guard matchesPID || matchesName else { continue }

            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  cgRect.width >= 380, cgRect.height >= 260 else { continue }

            let area = cgRect.width * cgRect.height
            if area > bestArea {
                bestArea = area
                let appKitY = primaryHeight - cgRect.origin.y - cgRect.height
                bestFrame = NSRect(x: cgRect.origin.x, y: appKitY, width: cgRect.width, height: cgRect.height)
                bestWindowNumber = (info[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
            }
        }
        guard let bestFrame else { return nil }
        return (bestFrame, bestWindowNumber)
    }
}

// MARK: - 系统设置窗口跟随器

/// 统一管理权限浮窗与「系统设置」窗口的绑定关系：
/// - 仅在「系统设置」处于前台（或正在拖拽图标 / 刚唤起系统设置的 1.5s 过渡期）时显示并贴靠其右下角；
/// - 切走其他应用时立即隐藏并暂停定时器，零后台耗电、不遮挡无关应用；
/// - 系统设置在前台时按 30Hz 跟随窗口移动与缩放，关闭系统设置时自动销毁。
@MainActor
private final class SystemSettingsAnchoredPanelTracker {
    private weak var panel: NSPanel?
    private let panelSize: CGSize
    private let onSystemSettingsClosed: () -> Void
    private let startedAt = Date()
    private var frameTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isDragging = false

    init(panel: NSPanel, panelSize: CGSize, onSystemSettingsClosed: @escaping () -> Void) {
        self.panel = panel
        self.panelSize = panelSize
        self.onSystemSettingsClosed = onSystemSettingsClosed
        installObservers()
        syncVisibilityAndAnchor()
    }

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
        syncVisibilityAndAnchor()
    }

    func invalidate() {
        stopTimer()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { center.removeObserver($0) }
        workspaceObservers.removeAll()
        panel = nil
    }

    private func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncVisibilityAndAnchor()
                }
            }
            workspaceObservers.append(observer)
        }
    }

    private func shouldTrackNow() -> Bool {
        if isDragging { return true }
        if PermissionGuideWindowAnchor.isSystemSettingsFrontmost() { return true }
        return Date().timeIntervalSince(startedAt) < 1.5
    }

    private func startTimerIfNeeded() {
        guard frameTimer == nil else { return }
        let timer = Timer(timeInterval: 0.033, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncVisibilityAndAnchor()
            }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func stopTimer() {
        frameTimer?.invalidate()
        frameTimer = nil
    }

    private func syncVisibilityAndAnchor() {
        guard let panel else {
            invalidate()
            return
        }
        if !PermissionGuideWindowAnchor.isSystemSettingsRunning(),
           Date().timeIntervalSince(startedAt) >= 2.0 {
            onSystemSettingsClosed()
            return
        }
        guard shouldTrackNow() else {
            stopTimer()
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }
        startTimerIfNeeded()
        if let anchored = PermissionGuideWindowAnchor.settingsWindowAnchor(for: panelSize) {
            if panel.frame.origin != anchored.origin {
                panel.setFrameOrigin(anchored.origin)
            }
            if !panel.isVisible {
                if anchored.windowNumber > 0 {
                    panel.order(.above, relativeTo: anchored.windowNumber)
                } else {
                    panel.orderFrontRegardless()
                }
            }
        } else if panel.isVisible && !isDragging {
            panel.orderOut(nil)
        }
    }
}

// MARK: - 权限引导窗口管理

@MainActor
final class PermissionGuideWindowManager {
    static let shared = PermissionGuideWindowManager()

    private var panel: NSPanel?
    private var timer: Timer?
    private var anchorTracker: SystemSettingsAnchoredPanelTracker?
    private var currentKind: OneBoardPermissionKind?
    private var isRevoke: Bool = false
    private var generation = UUID()
    private var flowStartTime: Date = Date()  // 最短保护期，防权限 API 缓存误判

    var hasActiveFlow: Bool { currentKind != nil }
    var activeKind: OneBoardPermissionKind? { currentKind }
    var shouldRelaunchIfTerminated: Bool {
        currentKind != nil
    }

    private init() {}

    func show(for kind: OneBoardPermissionKind, revokeMode: Bool = false) {
        // 先清理上一个流程与拖拽辅助卡，保证浮窗始终跟着当前权限走
        AppDragHelperPanel.shared.hide()
        hide()

        WindowSessionCoordinator.shared.beginPermissionFlow()
        currentKind = kind
        isRevoke = revokeMode
        flowStartTime = Date()  // 重置保护期

        // 打开系统设置（不再额外触发系统模态弹窗，避免授予辅助功能等权限时弹出无关录屏提示）
        PermissionManager.shared.openPrivacySetting(for: kind)

        // revoke 模式：只开系统设置 + 轮询，不显示引导窗
        if revokeMode {
            startPolling()
            return
        }

        // 授权模式：显示引导悬浮窗
        showGuidePanel(kind: kind)
        startPolling()
    }

    private func showGuidePanel(kind: OneBoardPermissionKind) {
        let size = kind.supportsAppDrag ? PermissionDragGuideCardView.size : PermissionGuideView.size
        let rootView: AnyView = kind.supportsAppDrag
            ? AnyView(PermissionDragGuideCardView(
                settingName: kind.systemSettingName,
                onDragStateChanged: { [weak self] dragging in
                    self?.anchorTracker?.setDragging(dragging)
                },
                onClose: { [weak self] in
                    self?.hide()
                }
            ))
            : AnyView(PermissionGuideView(kind: kind) { [weak self] in
                self?.hide()
            })
        let view = NSHostingView(rootView: rootView)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = view

        self.panel?.close()
        self.panel = panel
        WindowSessionCoordinator.shared.register(window: panel, role: .referenceFloating, windowID: "PermissionGuidePanel")
        self.anchorTracker?.invalidate()
        self.anchorTracker = SystemSettingsAnchoredPanelTracker(
            panel: panel,
            panelSize: size,
            onSystemSettingsClosed: { [weak self] in
                self?.hide()
            }
        )
    }

    func hide() {
        generation = UUID()
        timer?.invalidate()
        timer = nil
        anchorTracker?.invalidate()
        anchorTracker = nil
        if let panel {
            WindowSessionCoordinator.shared.unregister(window: panel)
            panel.close()
        }
        panel = nil
        currentKind = nil
        isRevoke = false
    }

    // MARK: - 轮询

    private func startPolling() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkPermission()
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func checkPermission() {
        guard let kind = currentKind else { return }

        // 最短保护期 1.5s：防止 AXIsProcessTrusted / CGPreflightScreenCaptureAccess 返回缓存值
        // 导致流程刚启动就被误判为「已完成」而关闭悬浮框
        guard Date().timeIntervalSince(flowStartTime) > 1.5 else { return }

        let granted: Bool
        switch kind {
        case .accessibility:    granted = PermissionManager.shared.hasAccessibilityPermission
        case .screenRecording:  granted = PermissionManager.shared.hasScreenRecordingPermission
        case .calendar:         granted = PermissionManager.shared.hasCalendarPermission
        case .reminders:        granted = PermissionManager.shared.hasRemindersPermission
        case .notifications:
            let expectedGeneration = generation
            Task { @MainActor in
                let granted = await PermissionManager.shared.hasNotificationPermission()
                guard self.generation == expectedGeneration, self.currentKind == kind else { return }
                let completed = self.isRevoke ? !granted : granted
                guard completed else { return }
                self.finishFlow()
            }
            return
        }

        let completed = isRevoke ? !granted : granted
        guard completed else { return }

        finishFlow()
    }

    private func finishFlow() {
        hide()

        // 恢复发起方窗口或外部应用 + 通知刷新
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            PermissionManager.shared.syncStoredPermissionStates()
            WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
            NotificationCenter.default.post(name: .permissionFlowCompleted, object: nil)
            NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        }
    }
}

// MARK: - 拖拽授权小窗

/// 打开系统权限列表时显示的可拖拽 OneBoard 引导卡，贴靠系统设置右下角，拖拽时仅拖出小巧的应用图标。
@MainActor
final class AppDragHelperPanel {
    static let shared = AppDragHelperPanel()
    private var panel: NSPanel?
    private var anchorTracker: SystemSettingsAnchoredPanelTracker?
    private init() {}

    func show(settingName: String) {
        PermissionGuideWindowManager.shared.hide()
        hide()
        let size = PermissionDragGuideCardView.size
        let view = NSHostingView(rootView: PermissionDragGuideCardView(
            settingName: settingName,
            onDragStateChanged: { [weak self] dragging in
                self?.anchorTracker?.setDragging(dragging)
            },
            onClose: { [weak self] in
                self?.hide()
            }
        ))
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = view
        self.panel = panel
        WindowSessionCoordinator.shared.register(window: panel, role: .referenceFloating, windowID: "AppDragHelperPanel")
        self.anchorTracker = SystemSettingsAnchoredPanelTracker(
            panel: panel,
            panelSize: size,
            onSystemSettingsClosed: { [weak self] in
                self?.hide()
            }
        )
    }

    func hide() {
        anchorTracker?.invalidate()
        anchorTracker = nil
        if let panel {
            WindowSessionCoordinator.shared.unregister(window: panel)
            panel.close()
        }
        panel = nil
    }
}

/// 原生 AppKit 拖拽源：点击整行任意位置即可开拖，但拖拽预览仅为居中的 36×36 应用小图标（不拖出一整条大卡片）。
private struct AppIconDragOverlay: NSViewRepresentable {
    let appURL: URL
    let onHoverChanged: (Bool) -> Void
    let onDragStateChanged: (Bool) -> Void

    func makeNSView(context: Context) -> AppIconDragSourceView {
        let view = AppIconDragSourceView()
        view.appURL = appURL
        view.onHoverChanged = onHoverChanged
        view.onDragStateChanged = onDragStateChanged
        return view
    }

    func updateNSView(_ nsView: AppIconDragSourceView, context: Context) {
        nsView.appURL = appURL
        nsView.onHoverChanged = onHoverChanged
        nsView.onDragStateChanged = onDragStateChanged
    }
}

private final class AppIconDragSourceView: NSView, NSDraggingSource {
    var appURL: URL = Bundle.main.bundleURL
    var onHoverChanged: ((Bool) -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false
    private var trackingArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
        NSCursor.closedHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 3 else { return }
        didStartDrag = true

        let iconSize: CGFloat = 36
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: iconSize, height: iconSize)

        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        item.setDraggingFrame(
            NSRect(x: current.x - iconSize / 2, y: current.y - iconSize / 2, width: iconSize, height: iconSize),
            contents: icon
        )
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : .copy
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        onDragStateChanged?(true)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        didStartDrag = false
        mouseDownPoint = nil
        onDragStateChanged?(false)
        NSCursor.arrow.set()
    }
}

/// 系统设置右下角拖放授权浮窗卡片：蓝色向上箭头 + 清晰提示语 + 可拖拽 OneBoard 应用条（拖出小图标）。
struct PermissionDragGuideCardView: View {
    static let size = CGSize(width: 316, height: 136)

    let settingName: String
    var onDragStateChanged: (Bool) -> Void = { _ in }
    let onClose: () -> Void

    @State private var isDragRowHovered = false
    @State private var isCloseHovered = false

    private var appDisplayName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "OneBoard"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 2)

                Text(L10n.format("拖放应用，以允许“%@”使用“%@”设置", appDisplayName, L10n.tr(settingName)))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isCloseHovered ? .primary : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(isCloseHovered ? Color.primary.opacity(0.08) : .clear)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isCloseHovered = $0 }
            }

            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                    .resizable()
                    .frame(width: 26, height: 26)

                Text(appDisplayName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(isDragRowHovered ? 0.08 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isDragRowHovered ? 0.18 : 0.10), lineWidth: 1)
            )
            .overlay(
                AppIconDragOverlay(
                    appURL: Bundle.main.bundleURL,
                    onHoverChanged: { isDragRowHovered = $0 },
                    onDragStateChanged: onDragStateChanged
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .help(L10n.tr("拖动图标到系统设置列表"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onDisappear {
            if isDragRowHovered {
                isDragRowHovered = false
                NSCursor.arrow.set()
            }
        }
    }
}

// MARK: - 权限引导视图（非拖放类权限：通知、日历、提醒事项）

struct PermissionGuideView: View {
    static let size = CGSize(width: 316, height: 128)
    let kind: OneBoardPermissionKind
    let onClose: () -> Void

    @State private var isCloseHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("开启") + " " + L10n.tr(kind.title))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L10n.tr(kind.guideText))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isCloseHovered ? .primary : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(isCloseHovered ? Color.primary.opacity(0.08) : .clear)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isCloseHovered = $0 }
            }

            HStack(spacing: 8) {
                Button(L10n.tr("打开设置")) { PermissionManager.shared.openPrivacySetting(for: kind) }
                Button(L10n.tr("返回")) {
                    onClose()
                    WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
                    NotificationCenter.default.post(name: .permissionFlowCompleted, object: nil)
                }
            }
            .buttonStyle(SettingsActionStyle())
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
