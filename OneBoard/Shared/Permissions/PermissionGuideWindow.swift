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

// MARK: - 权限引导窗口管理

@MainActor
final class PermissionGuideWindowManager {
    static let shared = PermissionGuideWindowManager()

    private var panel: NSPanel?
    private var timer: Timer?
    private var anchorTimer: Timer?
    private var currentKind: OneBoardPermissionKind?
    private var isRevoke: Bool = false
    private var generation = UUID()
    private var flowStartTime: Date = Date()  // 最短保护期，防权限 API 缓存误判

    var hasActiveFlow: Bool { currentKind != nil }
    var shouldRelaunchIfTerminated: Bool {
        currentKind != nil
    }

    private init() {}

    func show(for kind: OneBoardPermissionKind, revokeMode: Bool = false) {
        // 先清理上一个流程
        hide()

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
            ? AnyView(PermissionDragGuideCardView(settingName: kind.systemSettingName) { [weak self] in
                self?.hide()
            })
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

        let showStart = Date()
        if let anchored = PermissionGuideWindowAnchor.settingsWindowAnchor(for: size) {
            panel.setFrameOrigin(anchored.origin)
            if anchored.windowNumber > 0 {
                panel.order(.above, relativeTo: anchored.windowNumber)
            } else {
                panel.orderFrontRegardless()
            }
        }

        // 持续追踪「系统设置」窗口位置：仅在系统设置窗口实际可见时贴靠其右下角，最小化或隐藏时立即一同隐藏。
        anchorTimer?.invalidate()
        let expectedGeneration = generation
        let tracker = Timer(timeInterval: 0.2, repeats: true) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let self, let panel, self.generation == expectedGeneration, self.panel === panel else { return }
                if !PermissionGuideWindowAnchor.isSystemSettingsRunning(),
                   Date().timeIntervalSince(showStart) >= 2.0 {
                    self.hide()
                    return
                }
                if let anchored = PermissionGuideWindowAnchor.settingsWindowAnchor(for: size) {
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
                } else if panel.isVisible {
                    panel.orderOut(nil)
                }
            }
        }
        tracker.tolerance = 0.05
        RunLoop.main.add(tracker, forMode: .common)
        anchorTimer = tracker
    }

    func hide() {
        generation = UUID()
        timer?.invalidate()
        timer = nil
        anchorTimer?.invalidate()
        anchorTimer = nil
        panel?.close()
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

        // 恢复设置窗口 + 通知刷新
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            PermissionManager.shared.syncStoredPermissionStates()
            SettingsWindowManager.shared.bringToFront()
            NotificationCenter.default.post(name: .permissionFlowCompleted, object: nil)
            NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        }
    }
}

// MARK: - 拖拽授权小窗

/// 打开系统权限列表时显示的可拖拽 OneBoard 引导卡，贴靠系统设置右下角，支持将整个应用条直接拖入列表。
@MainActor
final class AppDragHelperPanel {
    static let shared = AppDragHelperPanel()
    private var panel: NSPanel?
    private var anchorTimer: Timer?
    private var generation = UUID()
    private init() {}

    func show(settingName: String) {
        hide()
        let currentGeneration = generation
        let size = PermissionDragGuideCardView.size
        let view = NSHostingView(rootView: PermissionDragGuideCardView(settingName: settingName) { [weak self] in
            self?.hide()
        })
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

        let showStart = Date()
        if let anchored = PermissionGuideWindowAnchor.settingsWindowAnchor(for: size) {
            panel.setFrameOrigin(anchored.origin)
            if anchored.windowNumber > 0 {
                panel.order(.above, relativeTo: anchored.windowNumber)
            } else {
                panel.orderFrontRegardless()
            }
        }

        // 持续追踪「系统设置」窗口右下角；最小化、隐藏或切走时同步隐藏，关闭系统设置时自动关闭。
        let tracker = Timer(timeInterval: 0.2, repeats: true) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let self, let panel, self.generation == currentGeneration, self.panel === panel else { return }
                if !PermissionGuideWindowAnchor.isSystemSettingsRunning(),
                   Date().timeIntervalSince(showStart) >= 2.0 {
                    self.hide()
                    return
                }
                if let anchored = PermissionGuideWindowAnchor.settingsWindowAnchor(for: size) {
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
                } else if panel.isVisible {
                    panel.orderOut(nil)
                }
            }
        }
        tracker.tolerance = 0.05
        RunLoop.main.add(tracker, forMode: .common)
        anchorTimer = tracker
    }

    func hide() {
        generation = UUID()
        anchorTimer?.invalidate()
        anchorTimer = nil
        panel?.close()
        panel = nil
    }
}

/// 系统设置右下角拖放授权浮窗卡片：蓝色向上箭头 + 清晰提示语 + 整行可拖拽 OneBoard 应用卡片。
struct PermissionDragGuideCardView: View {
    static let size = CGSize(width: 316, height: 136)

    let settingName: String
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
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .onHover { hovering in
                isDragRowHovered = hovering
                if hovering {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            .onDrag {
                NSItemProvider(object: Bundle.main.bundleURL as NSURL)
            }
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
                    SettingsWindowManager.shared.bringToFront()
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
