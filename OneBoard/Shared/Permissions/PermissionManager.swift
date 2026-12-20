import AppKit
import Carbon
import CoreLocation
import EventKit
import FinderSync
import ScreenCaptureKit
import SQLite3
import SwiftUI
import UserNotifications

/// 只在授权页或插件权限检查时读取授权状态，不启动定位。
@MainActor
final class LocationAuthorization: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = LocationAuthorization()
    private let manager = CLLocationManager()
    @Published private(set) var status: CLAuthorizationStatus = .notDetermined
    var granted: Bool { status == .authorizedAlways }
    var canRequest: Bool { status == .notDetermined }

    override private init() {
        super.init()
        status = manager.authorizationStatus
        manager.delegate = self
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        status = manager.authorizationStatus
    }

    func requestOrManage() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            openSettings()
        }
    }

    func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - 权限管理器

final class PermissionManager {
    static let shared = PermissionManager()
    private init() {}

    private var didShowFileAccessGuide = false
    private var confirmedScreenRecordingGrantedInSession = false
    private var confirmedCalendarGrantedInSession = false
    private var confirmedRemindersGrantedInSession = false

    private var systemSettingsObserver: NSObjectProtocol?
    private var lastOpenedSystemSettingsAt: Date?

    /// 当用户从 OneBoard 打开「系统设置」进行权限开关时，macOS 可能在用户点击「退出并重新打开」时终止进程；
    /// 300 秒内或系统设置仍在前台时，视为处于权限变更流程中。
    @MainActor var isRecentlyInSystemSettingsPermissionFlow: Bool {
        if let opened = lastOpenedSystemSettingsAt, Date().timeIntervalSince(opened) <= 300 {
            return true
        }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
    }

    @MainActor func clearSystemSettingsPermissionFlow() {
        lastOpenedSystemSettingsAt = nil
    }

    /// 菜单栏应用（accessory）在系统设置退出后不会被自动激活，设置窗口会落到其他窗口之后；
    /// 监听系统设置退出，把 OneBoard 设置窗口带回前台。
    @MainActor func returnToSettingsWhenSystemSettingsCloses() {
        if let systemSettingsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(systemSettingsObserver)
        }
        let registeredAt = Date()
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
                if Date().timeIntervalSince(registeredAt) <= 120 {
                    SettingsWindowManager.shared.bringToFrontIfVisible()
                }
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
        }
    }

    @MainActor func openFullDiskAccessSettings() {
        if let url = OneBoardSystemManagedCapability.fullDiskAccess.settingsURL {
            PermissionGuideWindowManager.shared.hide()
            lastOpenedSystemSettingsAt = Date()
            NSWorkspace.shared.open(url)
            returnToSettingsWhenSystemSettingsCloses()
            AppDragHelperPanel.shared.show(
                settingName: OneBoardSystemManagedCapability.fullDiskAccess.title
            )
        }
    }

    @MainActor func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            PermissionGuideWindowManager.shared.hide()
            AppDragHelperPanel.shared.hide()
            lastOpenedSystemSettingsAt = Date()
            NSWorkspace.shared.open(url)
            returnToSettingsWhenSystemSettingsCloses()
        }
    }

    /// 只读探测当前正在运行的浏览器与媒体应用的 Automation（Apple Events）授权状态，绝不主动弹窗或冷启动应用。
    func checkBrowserAutomationStatus() -> (grantedNames: [String], hasDenied: Bool) {
        #if ONEBOARD_MAC_APP_STORE
        return ([], false)
        #else
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var targets: [(bundleID: String, name: String)] = [
            ("com.apple.Safari", "Safari"),
            ("com.google.Chrome", "Chrome"),
            ("com.microsoft.edgemac", "Edge"),
            ("com.brave.browser", "Brave"),
            ("com.vivaldi.vivaldi", "Vivaldi"),
            ("company.thebrowser.Arc", "Arc"),
            ("com.apple.Music", "音乐"),
            ("com.spotify.client", "Spotify"),
        ]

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
        #endif
    }

    @MainActor func openSystemCapability(_ kind: OneBoardSystemManagedCapability) {
        switch kind {
        case .fullDiskAccess:
            openFullDiskAccessSettings()
        case .appManagement:
            if let url = kind.settingsURL {
                PermissionGuideWindowManager.shared.hide()
                lastOpenedSystemSettingsAt = Date()
                NSWorkspace.shared.open(url)
                returnToSettingsWhenSystemSettingsCloses()
                AppDragHelperPanel.shared.show(settingName: kind.title)
            }
        case .finderExtension:
            PermissionGuideWindowManager.shared.hide()
            AppDragHelperPanel.shared.hide()
            lastOpenedSystemSettingsAt = Date()
            openFinderExtensionSetting()
            returnToSettingsWhenSystemSettingsCloses()
        case .folderPreview:
            PermissionGuideWindowManager.shared.hide()
            AppDragHelperPanel.shared.hide()
            lastOpenedSystemSettingsAt = Date()
            openFinderExtensionSetting()
            returnToSettingsWhenSystemSettingsCloses()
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

    var hasAccessibilityPermission: Bool {
        #if ONEBOARD_MAC_APP_STORE
        false
        #else
        AXIsProcessTrusted()
        #endif
    }
    var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess() || confirmedScreenRecordingGrantedInSession
    }

    func markScreenRecordingGrantedInSession() {
        confirmedScreenRecordingGrantedInSession = true
    }

    func markCalendarGrantedInSession() {
        confirmedCalendarGrantedInSession = true
    }

    func markRemindersGrantedInSession() {
        confirmedRemindersGrantedInSession = true
    }

    /// 只读查询用户级 `TCC.db` 中的指定服务授权状态（若数据库不可读或无记录返回 `nil`）。
    private func checkUserTCCServiceIfReadable(_ service: String) -> Bool? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
        let bundleID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT auth_value FROM access WHERE service = ? AND client = ?"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        service.withCString { cStr in
            _ = sqlite3_bind_text(stmt, 1, cStr, -1, transient)
        }
        bundleID.withCString { cStr in
            _ = sqlite3_bind_text(stmt, 2, cStr, -1, transient)
        }
        var foundRecord = false
        while sqlite3_step(stmt) == SQLITE_ROW {
            foundRecord = true
            if sqlite3_column_int(stmt, 0) == 2 {
                return true
            }
        }
        return foundRecord ? false : nil
        #endif
    }

    func checkCalendarFromTCCIfReadable() -> Bool? {
        checkUserTCCServiceIfReadable("kTCCServiceCalendar")
    }

    func checkRemindersFromTCCIfReadable() -> Bool? {
        checkUserTCCServiceIfReadable("kTCCServiceReminders")
    }

    /// 只读查询 `TCC.db` 判断当前应用是否已获屏幕录制权限（若数据库不可读返回 `nil`，不触发任何系统弹窗）。
    func checkScreenRecordingFromTCCIfReadable() -> Bool? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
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

            let sql = "SELECT auth_value FROM access WHERE service = 'kTCCServiceScreenCapture' AND client = ?"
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
        #endif
    }
    /// 通过只读探测 `TCC.db` 检测当前签名进程是否真正生效完全磁盘访问权限（不会触发系统弹窗）。
    var hasFullDiskAccessPermission: Bool {
        #if ONEBOARD_MAC_APP_STORE
        return false
        #else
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
        #endif
    }
    var hasCalendarPermission: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        return confirmedCalendarGrantedInSession || status == .fullAccess || status == .authorized
    }
    var hasRemindersPermission: Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        return confirmedRemindersGrantedInSession || status == .fullAccess || status == .authorized
    }
    var hasFinderExtensionEnabled: Bool { FIFinderSyncController.isExtensionEnabled }

    /// 后台查询 FinderSync 扩展是否已在系统显式启用（`FIFinderSyncController.isExtensionEnabled` 在 macOS 15/26 非沙盒宿主中常误报 `false`，回退到 `pluginkit -m -v -i` 核验 `+` 显式启用标记）。
    func checkFinderExtensionEnabled() -> Bool {
        if FIFinderSyncController.isExtensionEnabled {
            return true
        }
        let mainID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        let embeddedBundleID: String? = Bundle.main.builtInPlugInsURL
            .map { $0.appendingPathComponent("OneBoardFinderSync.appex") }
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        let extensionID = embeddedBundleID ?? "\(mainID).Findersync"
        let result = ProcessRunner.run(
            executablePath: "/usr/bin/pluginkit",
            arguments: ["-m", "-v", "-i", extensionID],
            timeout: 2
        )
        guard result.exitCode == 0,
              let output = String(data: result.stdoutData, encoding: .utf8) else {
            return false
        }
        return Self.parseFinderExtensionPluginkitEnabled(
            output: output,
            bundleIdentifier: extensionID,
            expectedAppPath: Bundle.main.bundlePath
        )
    }

    /// FinderSync 扩展在 macOS 中默认关闭，只有用户在系统设置显式开启后 `pluginkit` 才会标为 `+`；空白/未选、`-`、`!` 均视为未启用。
    static func parseFinderExtensionPluginkitEnabled(
        output: String,
        bundleIdentifier: String,
        expectedAppPath: String? = nil
    ) -> Bool {
        let matchingLines = output
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { $0.contains(bundleIdentifier) }
        guard !matchingLines.isEmpty else { return false }

        let targetLines: [String]
        if let expectedAppPath, !expectedAppPath.isEmpty {
            let pathMatched = matchingLines.filter { $0.contains(expectedAppPath) }
            targetLines = pathMatched.isEmpty ? matchingLines : pathMatched
        } else {
            targetLines = matchingLines
        }

        return targetLines.contains { line in
            line.drop(while: \.isWhitespace).first == "+"
        }
    }

    /// 只读查询 `TCC.db` 判断当前应用是否已获得「App 管理」权限；若数据库不可读返回 `nil`。
    func checkAppManagementPermission() -> Bool? {
        #if ONEBOARD_MAC_APP_STORE
        return nil
        #else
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
        #endif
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
            let granted = try await EKEventStore().requestFullAccessToEvents()
            if granted { confirmedCalendarGrantedInSession = true }
            return granted
        } catch {
            AppLogger.shared.error("[PermissionManager] 日历权限请求失败: \(error)")
            return false
        }
    }

    func requestRemindersAccess() async -> Bool {
        do {
            let granted = try await EKEventStore().requestFullAccessToReminders()
            if granted { confirmedRemindersGrantedInSession = true }
            return granted
        } catch {
            AppLogger.shared.error("[PermissionManager] 提醒事项权限请求失败: \(error)")
            return false
        }
    }

    /// 触发辅助功能 TCC 注册，使系统列表中出现当前签名应用。
    func requestAccessibilityAccess() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        #endif
    }

    /// 触发系统屏幕录制 TCC 注册，避免更换签名证书或首次安装后系统列表中缺少当前应用条目。
    func requestScreenRecordingAccess() {
        SCShareableContent.getWithCompletionHandler { _, _ in }
    }

    /// `CGPreflightScreenCaptureAccess()` 在同一进程生命周期内可能持续返回旧的 `false` 缓存；
    /// 主动触发截图时用 ScreenCaptureKit 做一次实时校验，确保授权后立即生效。
    func checkScreenRecordingPermissionLive() async -> Bool {
        if hasScreenRecordingPermission { return true }
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            markScreenRecordingGrantedInSession()
            return true
        } catch {
            return false
        }
    }

    func hasNotificationPermission() async -> Bool {
        // 命令行和独立渲染进程没有应用代理，创建通知中心会抛出 Objective-C 异常。
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    func requestNotificationAccess() async -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                AppLogger.shared.error("[PermissionManager] 通知权限请求失败: \(error)")
                return false
            }
        default:
            return false
        }
    }

    @MainActor func promptAccessibilityPermission() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        promptPermission(.accessibility)
        #endif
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
            Task { @MainActor in
                PermissionManager.shared.lastOpenedSystemSettingsAt = Date()
            }
            NSWorkspace.shared.open(url)
            Task { @MainActor in
                PermissionManager.shared.returnToSettingsWhenSystemSettingsCloses()
                if PermissionGuideWindowManager.shared.activeKind != kind {
                    PermissionGuideWindowManager.shared.hide()
                }
                if kind.supportsAppDrag {
                    if !PermissionGuideWindowManager.shared.hasActiveFlow {
                        AppDragHelperPanel.shared.show(settingName: kind.systemSettingName)
                    }
                } else {
                    AppDragHelperPanel.shared.hide()
                }
            }
        }
    }

    func openFinderExtensionSetting() {
        FIFinderSyncController.showExtensionManagementInterface()
    }

    func resetPrivacyAuthorizations() throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
        try resetPrivacyAuthorizations(for: privacyBundleIdentifiers)
        syncStoredPermissionStates()
        NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        #endif
    }

    func resetPrivacyAuthorization(for kind: OneBoardPermissionKind) throws {
        #if ONEBOARD_MAC_APP_STORE
        throw CocoaError(.featureUnsupported)
        #else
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
        if kind == .calendar { confirmedCalendarGrantedInSession = false }
        if kind == .reminders { confirmedRemindersGrantedInSession = false }
        syncStoredPermissionStates()
        NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        #endif
    }

    func syncStoredPermissionStates() {
        let keys = Constants.UserDefaultsKeys.self
        UserDefaults.standard.set(hasAccessibilityPermission, forKey: keys.accessibilityPermissionEnabled)
        UserDefaults.standard.set(hasScreenRecordingPermission, forKey: keys.screenRecordingPermissionEnabled)
    }

    private func resetPrivacyAuthorization(service: String, bundleID: String) throws {
        let result = ProcessRunner.run(
            executablePath: "/usr/bin/tccutil",
            arguments: ["reset", service, bundleID],
            timeout: 5
        )
        guard result.exitCode == 0 else {
            throw PrivacyAuthorizationResetError(service: service, status: result.exitCode)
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
