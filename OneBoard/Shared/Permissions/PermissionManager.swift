import AppKit
import Carbon
import EventKit
import FinderSync
import ScreenCaptureKit
import SQLite3
import SwiftUI
import UserNotifications

// MARK: - 权限管理器

final class PermissionManager {
    static let shared = PermissionManager()
    private init() {}

    private var didShowFileAccessGuide = false

    private var systemSettingsObserver: NSObjectProtocol?

    /// 菜单栏应用（accessory）在系统设置退出后不会被自动激活，设置窗口会落到其他窗口之后；
    /// 监听系统设置退出，把 OneBoard 设置窗口带回前台。
    @MainActor func returnToSettingsWhenSystemSettingsCloses() {
        if let systemSettingsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(systemSettingsObserver)
        }
        systemSettingsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == "com.apple.systempreferences" else { return }
            Task { @MainActor in
                guard let self else { return }
                if let observer = self.systemSettingsObserver {
                    NSWorkspace.shared.notificationCenter.removeObserver(observer)
                    self.systemSettingsObserver = nil
                }
                AppDragHelperPanel.shared.hide()
                SettingsWindowManager.shared.bringToFront()
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
        }
    }

    @MainActor func openFullDiskAccessSettings() {
        if let url = OneBoardSystemManagedCapability.fullDiskAccess.settingsURL {
            NSWorkspace.shared.open(url)
            returnToSettingsWhenSystemSettingsCloses()
            AppDragHelperPanel.shared.show(
                settingName: OneBoardSystemManagedCapability.fullDiskAccess.title
            )
        }
    }

    @MainActor func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
            returnToSettingsWhenSystemSettingsCloses()
        }
    }

    /// 只读探测当前正在运行的浏览器与媒体应用的 Automation（Apple Events）授权状态，绝不主动弹窗或冷启动应用。
    func checkBrowserAutomationStatus() -> (grantedNames: [String], hasDenied: Bool) {
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var targets: [(bundleID: String, name: String)] = SupportedBrowser.allCases.map {
            ($0.bundleIdentifier, $0.displayName)
        }
        targets.append(("com.apple.Music", "音乐"))
        targets.append(("com.spotify.client", "Spotify"))

        var granted: [String] = []
        var hasDenied = false

        for target in targets where runningIDs.contains(target.bundleID) {
            let bundleData = Data(target.bundleID.utf8)
            var desc = AEAddressDesc()
            let createStatus = bundleData.withUnsafeBytes { rawBuffer -> OSErr in
                guard let baseAddress = rawBuffer.baseAddress else { return OSErr(paramErr) }
                return AECreateDesc(typeApplicationBundleID, baseAddress, rawBuffer.count, &desc)
            }
            guard createStatus == noErr else { continue }
            defer { AEDisposeDesc(&desc) }

            let permStatus = AEDeterminePermissionToAutomateTarget(&desc, typeWildCard, typeWildCard, false)
            if permStatus == noErr {
                granted.append(target.name)
            } else if permStatus == OSStatus(errAEEventNotPermitted) {
                hasDenied = true
            }
        }
        return (granted, hasDenied)
    }

    @MainActor func openSystemCapability(_ kind: OneBoardSystemManagedCapability) {
        switch kind {
        case .fullDiskAccess:
            openFullDiskAccessSettings()
        case .appManagement:
            if let url = kind.settingsURL {
                NSWorkspace.shared.open(url)
                returnToSettingsWhenSystemSettingsCloses()
                AppDragHelperPanel.shared.show(settingName: kind.title)
            }
        case .finderExtension:
            openFinderExtensionSetting()
            returnToSettingsWhenSystemSettingsCloses()
        case .folderPreview:
            if let url = kind.settingsURL {
                NSWorkspace.shared.open(url)
                returnToSettingsWhenSystemSettingsCloses()
            }
        }
    }

    /// 只检查路径形态，不通过读文件探测系统授权状态。
    static func isOtherAppDataURL(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").path
        return ["Containers", "Group Containers"].contains { directory in
            let root = library + "/" + directory
            return path == root || path.hasPrefix(root + "/")
        }
    }

    static func isFileAccessDenied(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain,
           [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code) { return true }
        if error.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isFileAccessDenied(underlying)
        }
        return false
    }

    /// 只响应实际访问失败，不读取受保护文件探测权限；本次运行取消后不反复打扰。
    @MainActor func handleFileAccessError(_ error: Error) {
        guard Self.isFileAccessDenied(error), !didShowFileAccessGuide else { return }
        didShowFileAccessGuide = true
        let alert = NSAlert()
        alert.messageText = L10n.tr("文件访问被拒绝")
        alert.informativeText = L10n.tr("请在系统设置开启完全磁盘访问权限后重启 OneBoard。")
        alert.addButton(withTitle: L10n.tr("前往授权"))
        alert.addButton(withTitle: L10n.tr("暂不授权"))
        if alert.runModal() == .alertFirstButtonReturn { openSystemCapability(.fullDiskAccess) }
    }

    var hasAccessibilityPermission: Bool { AXIsProcessTrusted() }
    var hasScreenRecordingPermission: Bool { CGPreflightScreenCaptureAccess() }
    /// 通过只读探测 `TCC.db` 检测当前签名进程是否真正生效完全磁盘访问权限（不会触发系统弹窗）。
    var hasFullDiskAccessPermission: Bool {
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path,
            "/Library/Application Support/com.apple.TCC/TCC.db",
        ]
        for path in candidates {
            let fd = open(path, O_RDONLY | O_NONBLOCK)
            if fd >= 0 {
                close(fd)
                return true
            }
        }
        return false
    }
    var hasCalendarPermission: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var hasRemindersPermission: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    var hasFinderExtensionEnabled: Bool { FIFinderSyncController.isExtensionEnabled }

    /// 只读查询 `TCC.db` 判断当前应用是否已获得「App 管理」权限；若数据库不可读返回 `nil`。
    func checkAppManagementPermission() -> Bool? {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        let candidates = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path,
        ]
        var anyReadable = false
        for path in candidates {
            var db: OpaquePointer?
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if let db { sqlite3_close(db) }
                continue
            }
            defer { sqlite3_close(db) }

            let sql = "SELECT auth_value FROM access WHERE service = 'kTCCServiceSystemPolicyAppBundles' AND client = ?"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(stmt) }
            anyReadable = true

            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            bundleID.withCString { cStr in
                _ = sqlite3_bind_text(stmt, 1, cStr, -1, transient)
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if sqlite3_column_int(stmt, 0) == 2 {
                    return true
                }
            }
        }
        return anyReadable ? false : nil
    }

    /// 通过 `pluginkit` 查询文件夹预览扩展是否已在系统启用（需在后台线程调用）。
    func checkFolderPreviewExtensionEnabled() -> Bool {
        let mainID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        let extensionID = "\(mainID).folder-preview"
        let result = ProcessRunner.run(
            executablePath: "/usr/bin/pluginkit",
            arguments: ["-m", "-i", extensionID],
            timeout: 2
        )
        guard result.exitCode == 0,
              let output = String(data: result.stdoutData, encoding: .utf8) else {
            return false
        }
        return Self.parsePluginkitEnabled(output: output, bundleIdentifier: extensionID)
    }

    static func parsePluginkitEnabled(output: String, bundleIdentifier: String) -> Bool {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard line.contains(bundleIdentifier) else { continue }
            let trimmed = line.drop(while: \.isWhitespace)
            guard let first = trimmed.first else { continue }
            return first != "-" && first != "!"
        }
        return false
    }
    var isCalendarAuthorizationNotDetermined: Bool { EKEventStore.authorizationStatus(for: .event) == .notDetermined }
    var isRemindersAuthorizationNotDetermined: Bool { EKEventStore.authorizationStatus(for: .reminder) == .notDetermined }

    func requestCalendarAccess() async -> Bool {
        do {
            return try await AppleEventKitStore.shared.eventStore.requestFullAccessToEvents()
        } catch {
            AppLogger.shared.error("[PermissionManager] 日历权限请求失败: \(error)")
            return false
        }
    }

    func requestRemindersAccess() async -> Bool {
        do {
            return try await AppleEventKitStore.shared.eventStore.requestFullAccessToReminders()
        } catch {
            AppLogger.shared.error("[PermissionManager] 提醒事项权限请求失败: \(error)")
            return false
        }
    }

    /// 触发辅助功能 TCC 注册，使系统列表中出现当前签名应用。
    func requestAccessibilityAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// 触发系统屏幕录制 TCC 注册，避免更换签名证书或首次安装后系统列表中缺少当前应用条目。
    func requestScreenRecordingAccess() {
        SCShareableContent.getWithCompletionHandler { _, _ in }
    }

    /// `CGPreflightScreenCaptureAccess()` 在同一进程生命周期内可能持续返回旧的 `false` 缓存；
    /// 主动触发截图时用 ScreenCaptureKit 做一次实时校验，确保授权后立即生效。
    func checkScreenRecordingPermissionLive() async -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return true
        } catch {
            return false
        }
    }

    func hasNotificationPermission() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    @MainActor func promptAccessibilityPermission() {
        promptPermission(.accessibility)
    }

    @MainActor func promptScreenRecordingPermission() {
        promptPermission(.screenRecording)
    }

    @MainActor func promptNotificationPermission() {
        SystemCapabilityViewModel.shared.setNotificationEnabled(true)
    }

    @MainActor func promptPermission(_ kind: OneBoardPermissionKind) {
        PermissionGuideWindowManager.shared.show(for: kind)
    }

    func openPrivacySetting(for kind: OneBoardPermissionKind) {
        let urlStr: String
        switch kind {
        case .accessibility:
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording:
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .notifications:
            urlStr = "x-apple.systempreferences:com.apple.preference.notifications"
        case .calendar:
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        case .reminders:
            urlStr = "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
        }
        if let url = URL(string: urlStr) {
            NSWorkspace.shared.open(url)
            Task { @MainActor in
                PermissionManager.shared.returnToSettingsWhenSystemSettingsCloses()
                if kind.supportsAppDrag,
                   !PermissionGuideWindowManager.shared.hasActiveFlow {
                    AppDragHelperPanel.shared.show(settingName: kind.systemSettingName)
                }
            }
        }
    }

    func openFinderExtensionSetting() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    func resetPrivacyAuthorizations() throws {
        try resetPrivacyAuthorizations(for: privacyBundleIdentifiers)
        syncStoredPermissionStates()
        NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
    }

    func resetPrivacyAuthorization(for kind: OneBoardPermissionKind) throws {
        let service: String
        switch kind {
        case .accessibility:
            service = "Accessibility"
        case .screenRecording:
            service = "ScreenCapture"
        case .notifications:
            service = "UserNotifications"
        case .calendar:
            service = "Calendar"
        case .reminders:
            service = "Reminders"
        }
        var failures: [Error] = []
        for bundleID in privacyBundleIdentifiers {
            do {
                try resetPrivacyAuthorization(service: service, bundleID: bundleID)
            } catch {
                failures.append(error)
            }
        }
        if let failure = failures.first {
            throw failure
        }
        syncStoredPermissionStates()
        NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
    }

    func syncStoredPermissionStates() {
        let keys = Constants.UserDefaultsKeys.self
        UserDefaults.standard.set(hasAccessibilityPermission, forKey: keys.accessibilityPermissionEnabled)
        UserDefaults.standard.set(hasScreenRecordingPermission, forKey: keys.screenRecordingPermissionEnabled)
    }

    private func resetPrivacyAuthorization(service: String, bundleID: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, bundleID]
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw PrivacyAuthorizationResetError(service: service, status: process.terminationStatus)
        }
    }

    private var privacyBundleIdentifiers: [String] {
        let current = Bundle.main.bundleIdentifier
        let known = [
            current,
            "com.oneboard.mac",
            "com.oneboard.mac.dev",
            "com.oneboard.mac.dev2",
            "com.oneboard.mac.Findersync",
            "com.oneboard.mac.Findersync.dev",
            "com.oneboard.mac.Findersync.dev2",
            "com.oneboard.mac.folder-preview",
            "com.oneboard.mac.dev.folder-preview",
            "com.oneboard.mac.dev2.folder-preview",
            "com.oneboard.mac.widgets",
            "com.oneboard.mac.widgets.dev",
            "com.oneboard.mac.widgets.dev2",
        ]
        return Array(Set(known.compactMap { $0 })).sorted()
    }

    private func resetPrivacyAuthorizations(for bundleIDs: [String]) throws {
        var failures: [String] = []
        for bundleID in bundleIDs {
            for service in Self.privacyServices {
                do {
                    try resetPrivacyAuthorization(service: service, bundleID: bundleID)
                } catch {
                    failures.append("\(bundleID) \(service): \(error.localizedDescription)")
                }
            }
        }

        if !failures.isEmpty {
            throw PrivacyAuthorizationResetFailures(failures: failures)
        }
    }

    static let privacyServices = [
        "All", "Accessibility", "ScreenCapture", "ListenEvent", "PostEvent",
        "SystemPolicyAllFiles", "SystemPolicyDesktopFolder", "SystemPolicyDocumentsFolder",
        "SystemPolicyDownloadsFolder", "SystemPolicyRemovableVolumes", "SystemPolicyNetworkVolumes",
        "AppleEvents", "UserNotifications", "Calendar", "Reminders",
    ]
}

struct PrivacyAuthorizationResetError: LocalizedError {
    let service: String
    let status: Int32

    var errorDescription: String? {
        "\(service) 授权记录清除失败（退出码 \(status)）"
    }
}

struct PrivacyAuthorizationResetFailures: LocalizedError {
    let failures: [String]

    var errorDescription: String? {
        failures.joined(separator: "\n")
    }
}

// MARK: - 权限流程完成通知

extension Notification.Name {
    static let permissionFlowCompleted = Notification.Name("OneBoardPermissionFlowCompleted")
    static let systemCapabilityStatusDidChange = Notification.Name("OneBoardSystemCapabilityStatusDidChange")
}

enum OneBoardSystemManagedCapability: String, CaseIterable, Identifiable {
    case fullDiskAccess
    case appManagement
    case finderExtension
    case folderPreview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fullDiskAccess: return "完全磁盘访问权限"
        case .appManagement: return "App 管理"
        case .finderExtension: return "Finder 扩展"
        case .folderPreview: return "文件夹预览"
        }
    }

    var icon: String {
        switch self {
        case .fullDiskAccess: return "internaldrive"
        case .appManagement: return "app.badge.checkmark"
        case .finderExtension: return "doc.badge.plus"
        case .folderPreview: return "folder"
        }
    }

    var detail: String {
        switch self {
        case .fullDiskAccess: return ""
        case .appManagement: return "彻底卸载与更新应用"
        case .finderExtension: return "右键新建文件"
        case .folderPreview: return "空格预览文件夹"
        }
    }

    var settingsURL: URL? {
        switch self {
        case .fullDiskAccess:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
        case .appManagement:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")
        case .finderExtension:
            return nil
        case .folderPreview:
            return URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        }
    }
}

enum OneBoardPermissionKind: Equatable {
    case accessibility
    case screenRecording
    case notifications
    case calendar
    case reminders

    var title: String {
        switch self {
        case .accessibility: return "辅助功能"
        case .screenRecording: return "屏幕录制"
        case .notifications: return "通知"
        case .calendar: return "日历"
        case .reminders: return "提醒事项"
        }
    }

    /// 对应 macOS 系统设置页面中显示的权限名称，用于拖放引导文案。
    var systemSettingName: String {
        switch self {
        case .accessibility: return "辅助功能"
        case .screenRecording: return "录屏与系统录音"
        case .notifications: return "通知"
        case .calendar: return "日历"
        case .reminders: return "提醒事项"
        }
    }

    var supportsAppDrag: Bool {
        switch self {
        case .accessibility, .screenRecording:
            return true
        case .notifications, .calendar, .reminders:
            return false
        }
    }

    var systemImage: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "record.circle"
        case .notifications: return "bell.badge"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        }
    }

    var guideText: String {
        switch self {
        case .accessibility:
            return "开启 OneBoard；未列出时用 + 添加应用"
        case .screenRecording:
            return "开启 OneBoard，按系统提示重启应用"
        case .notifications:
            return "在系统设置里允许 OneBoard 发送通知"
        case .calendar:
            return "在系统设置里允许 OneBoard 访问日历"
        case .reminders:
            return "在系统设置里允许 OneBoard 访问提醒事项"
        }
    }
}

// MARK: - 系统设置右下角贴靠定位

@MainActor
private enum PermissionGuideWindowAnchor {
    /// 优先返回贴靠「系统设置」窗口右下角内部（14pt 内边距）的坐标；若窗口尚未出现返回 nil。
    static func settingsWindowOrigin(for panelSize: CGSize) -> NSPoint? {
        guard let settingsFrame = systemSettingsWindowFrame() else { return nil }
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(settingsFrame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? settingsFrame
        let desiredX = settingsFrame.maxX - panelSize.width - 14
        let desiredY = settingsFrame.minY + 14
        let clampedX = min(max(desiredX, visible.minX + 12), visible.maxX - panelSize.width - 12)
        let clampedY = min(max(desiredY, visible.minY + 12), visible.maxY - panelSize.height - 12)
        return NSPoint(x: clampedX, y: clampedY)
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

    private static func systemSettingsWindowFrame() -> NSRect? {
        let targetPIDs = Set(
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
                .map(\.processIdentifier)
        )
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
            }
        }
        return bestFrame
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
        guard !isRevoke else { return false }
        return currentKind == .screenRecording
    }

    private init() {}

    func show(for kind: OneBoardPermissionKind, revokeMode: Bool = false) {
        // 先清理上一个流程
        hide()

        currentKind = kind
        isRevoke = revokeMode
        flowStartTime = Date()  // 重置保护期

        // 非撤销模式下统一先触发当前签名二进制的 TCC 注册，确保系统列表中显示最新签名条目。
        if !revokeMode {
            switch kind {
            case .accessibility:
                PermissionManager.shared.requestAccessibilityAccess()
            case .screenRecording:
                PermissionManager.shared.requestScreenRecordingAccess()
            case .notifications, .calendar, .reminders:
                break
            }
        }

        // 打开系统设置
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
        if let anchored = PermissionGuideWindowAnchor.settingsWindowOrigin(for: size) {
            panel.setFrameOrigin(anchored)
            panel.orderFrontRegardless()
        }

        // 持续追踪「系统设置」窗口位置：冷启动出现后立即贴靠其右下角，拖动/缩放时同步跟随。
        anchorTimer?.invalidate()
        let expectedGeneration = generation
        let tracker = Timer(timeInterval: 0.2, repeats: true) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let self, let panel, self.generation == expectedGeneration, self.panel === panel else { return }
                if let anchored = PermissionGuideWindowAnchor.settingsWindowOrigin(for: size) {
                    if panel.frame.origin != anchored {
                        panel.setFrameOrigin(anchored)
                    }
                    if !panel.isVisible {
                        panel.orderFrontRegardless()
                    }
                } else if !panel.isVisible, Date().timeIntervalSince(showStart) >= 1.5 {
                    panel.setFrameOrigin(PermissionGuideWindowAnchor.fallbackScreenOrigin(for: size))
                    panel.orderFrontRegardless()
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
        if let anchored = PermissionGuideWindowAnchor.settingsWindowOrigin(for: size) {
            panel.setFrameOrigin(anchored)
            panel.orderFrontRegardless()
        }

        // 持续追踪「系统设置」窗口右下角，兼容系统设置冷启动延迟以及拖动/缩放窗口。
        let tracker = Timer(timeInterval: 0.2, repeats: true) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let self, let panel, self.generation == currentGeneration, self.panel === panel else { return }
                if let anchored = PermissionGuideWindowAnchor.settingsWindowOrigin(for: size) {
                    if panel.frame.origin != anchored {
                        panel.setFrameOrigin(anchored)
                    }
                    if !panel.isVisible {
                        panel.orderFrontRegardless()
                    }
                } else if !panel.isVisible, Date().timeIntervalSince(showStart) >= 1.5 {
                    panel.setFrameOrigin(PermissionGuideWindowAnchor.fallbackScreenOrigin(for: size))
                    panel.orderFrontRegardless()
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
