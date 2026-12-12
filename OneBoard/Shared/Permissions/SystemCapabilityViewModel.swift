import AppKit
import Foundation
import LaunchAtLogin

protocol SystemPermissionProviding {
    var hasAccessibilityPermission: Bool { get }
    var hasScreenRecordingPermission: Bool { get }
    var hasFullDiskAccessPermission: Bool { get }
    var hasCalendarPermission: Bool { get }
    var hasRemindersPermission: Bool { get }
    var hasFinderExtensionEnabled: Bool { get }
    func checkAppManagementPermission() -> Bool?
    func checkFolderPreviewExtensionEnabled() -> Bool
    func checkBrowserAutomationStatus() -> (grantedNames: [String], hasDenied: Bool)
    func hasNotificationPermission() async -> Bool
    func showPermissionGuide(for kind: OneBoardPermissionKind)
    func resetAuthorization(for kind: OneBoardPermissionKind) throws
}

extension SystemPermissionProviding {
    var hasFullDiskAccessPermission: Bool { false }
    var hasFinderExtensionEnabled: Bool { false }
    func checkAppManagementPermission() -> Bool? { nil }
    func checkFolderPreviewExtensionEnabled() -> Bool { false }
    func checkBrowserAutomationStatus() -> (grantedNames: [String], hasDenied: Bool) { ([], false) }
}

protocol GatewayHelperStatusProviding: Sendable {
    func isHelperInstalled() -> Bool
    func installHelper() throws
    func uninstallHelper() throws
}

protocol LaunchAtLoginProviding: AnyObject {
    var isEnabled: Bool { get set }
}

extension PermissionManager: SystemPermissionProviding {
    func showPermissionGuide(for kind: OneBoardPermissionKind) {
        Task { @MainActor in
            PermissionGuideWindowManager.shared.show(for: kind)
        }
    }

    func resetAuthorization(for kind: OneBoardPermissionKind) throws {
        try resetPrivacyAuthorization(for: kind)
    }
}

extension GatewayService: GatewayHelperStatusProviding {}

final class DefaultLaunchAtLoginProvider: LaunchAtLoginProviding {
    var isEnabled: Bool {
        get { LaunchAtLogin.isEnabled }
        set { LaunchAtLogin.isEnabled = newValue }
    }
}

@MainActor
final class SystemCapabilityViewModel: ObservableObject {
    static let shared = SystemCapabilityViewModel()

    @Published private(set) var accessibilityGranted = false
    @Published private(set) var screenRecordingGranted = false
    @Published private(set) var fullDiskAccessGranted = false
    @Published private(set) var appManagementGranted: Bool? = nil
    @Published private(set) var finderExtensionEnabled = false
    @Published private(set) var folderPreviewEnabled = false
    @Published private(set) var browserAutomationGrantedNames: [String] = []
    @Published private(set) var browserAutomationHasDenied = false
    @Published private(set) var notificationGranted = false
    @Published private(set) var calendarGranted = false
    @Published private(set) var remindersGranted = false
    @Published private(set) var gatewayHelperInstalled = false
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var activePermissionOperation: OneBoardPermissionKind?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    /// 当前正在请求的权限（UI 用于显示 spinner）
    @Published private(set) var permissionRequestingKind: OneBoardPermissionKind?

    private let permissions: SystemPermissionProviding
    private let gatewayHelper: GatewayHelperStatusProviding
    private let launchAtLogin: LaunchAtLoginProviding
    private let authorizer: SensitiveOperationAuthorizing
    private let confirmsDisablePermission: @MainActor (OneBoardPermissionKind) -> Bool

    init(
        permissions: SystemPermissionProviding = PermissionManager.shared,
        gatewayHelper: GatewayHelperStatusProviding = GatewayService(),
        launchAtLogin: LaunchAtLoginProviding = DefaultLaunchAtLoginProvider(),
        authorizer: SensitiveOperationAuthorizing = SensitiveOperationAuthorizer(),
        confirmsDisablePermission: @escaping @MainActor (OneBoardPermissionKind) -> Bool = SystemCapabilityViewModel.confirmDisablePermission
    ) {
        self.permissions = permissions
        self.gatewayHelper = gatewayHelper
        self.launchAtLogin = launchAtLogin
        self.authorizer = authorizer
        self.confirmsDisablePermission = confirmsDisablePermission
        refresh()
    }

    func refresh() {
        accessibilityGranted = permissions.hasAccessibilityPermission
        screenRecordingGranted = permissions.hasScreenRecordingPermission
        fullDiskAccessGranted = permissions.hasFullDiskAccessPermission
        finderExtensionEnabled = permissions.hasFinderExtensionEnabled
        calendarGranted = permissions.hasCalendarPermission
        remindersGranted = permissions.hasRemindersPermission
        launchAtLoginEnabled = launchAtLogin.isEnabled
        PermissionManager.shared.syncStoredPermissionStates()
        // Helper、pluginkit 与 TCC 只读探测会启动子进程或读库，不能在主线程阻塞。
        Task { [permissions, gatewayHelper] in
            async let installedTask = Task.detached(priority: .utility) {
                gatewayHelper.isHelperInstalled()
            }.value
            async let appManagementTask = Task.detached(priority: .utility) {
                permissions.checkAppManagementPermission()
            }.value
            async let folderPreviewTask = Task.detached(priority: .utility) {
                permissions.checkFolderPreviewExtensionEnabled()
            }.value
            async let automationTask = Task.detached(priority: .utility) {
                permissions.checkBrowserAutomationStatus()
            }.value
            let (installed, appMgmt, folderPreview, automation) = await (installedTask, appManagementTask, folderPreviewTask, automationTask)
            let granted = await permissions.hasNotificationPermission()
            await MainActor.run {
                self.gatewayHelperInstalled = installed
                self.appManagementGranted = appMgmt
                self.folderPreviewEnabled = folderPreview
                self.browserAutomationGrantedNames = automation.grantedNames
                self.browserAutomationHasDenied = automation.hasDenied
                self.notificationGranted = granted
                UserDefaults.standard.set(granted, forKey: Constants.UserDefaultsKeys.notificationPermissionEnabled)
            }
        }
    }

    func setAccessibilityEnabled(_ enabled: Bool) {
        setPermission(.accessibility, enabled: enabled)
    }

    func setScreenRecordingEnabled(_ enabled: Bool) {
        setPermission(.screenRecording, enabled: enabled)
    }

    func setNotificationEnabled(_ enabled: Bool) {
        if enabled {
            activePermissionOperation = .notifications
            Task { @MainActor in
                let granted = await TodoReminderService.shared.requestPermission()
                if granted {
                    SettingsWindowManager.shared.bringToFront()
                } else {
                    permissions.showPermissionGuide(for: .notifications)
                }
                refresh()
                schedulePermissionRefresh()
                activePermissionOperation = nil
            }
            return
        }
        setPermission(.notifications, enabled: false)
    }

    func setCalendarEnabled(_ enabled: Bool) {
        if enabled {
            activePermissionOperation = .calendar
            permissionRequestingKind = .calendar
            let wasNotDetermined = PermissionManager.shared.isCalendarAuthorizationNotDetermined
            Task { @MainActor in
                let granted = await PermissionManager.shared.requestCalendarAccess()
                if granted {
                    UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
                    AppleCalendarSyncService.shared.reloadCurrentMonth()
                    SettingsWindowManager.shared.bringToFront()
                } else {
                    UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
                    if wasNotDetermined {
                        SettingsWindowManager.shared.bringToFront()
                    } else {
                        permissions.showPermissionGuide(for: .calendar)
                    }
                }
                refresh()
                schedulePermissionRefresh()
                activePermissionOperation = nil
            }
            return
        }
        setPermission(.calendar, enabled: false)
    }

    func setRemindersEnabled(_ enabled: Bool) {
        if enabled {
            activePermissionOperation = .reminders
            permissionRequestingKind = .reminders
            let wasNotDetermined = PermissionManager.shared.isRemindersAuthorizationNotDetermined
            Task { @MainActor in
                let granted = await PermissionManager.shared.requestRemindersAccess()
                if granted {
                    UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
                    await TodoListViewModel.shared.syncWithAppleReminders()
                    SettingsWindowManager.shared.bringToFront()
                } else {
                    UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
                    if wasNotDetermined {
                        SettingsWindowManager.shared.bringToFront()
                    } else {
                        permissions.showPermissionGuide(for: .reminders)
                    }
                }
                refresh()
                schedulePermissionRefresh()
                activePermissionOperation = nil
            }
            return
        }
        setPermission(.reminders, enabled: false)
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        launchAtLogin.isEnabled = enabled
        launchAtLoginEnabled = launchAtLogin.isEnabled
        UserDefaults.standard.set(launchAtLoginEnabled, forKey: Constants.UserDefaultsKeys.launchAtLogin)
        if launchAtLoginEnabled != enabled {
            statusMessage = "开机自启未能启用，请确认 OneBoard 位于 /Applications，且登录项 Helper 已正确打包并签名。"
        } else {
            statusMessage = enabled ? "开机自启已启用" : "开机自启已关闭"
        }
        NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
    }

    func setGatewayHelperEnabled(_ enabled: Bool) {
        statusMessage = enabled ? "正在安装 OneBoard 网关免密 Helper..." : "正在卸载 OneBoard 网关免密 Helper..."
        Task { [gatewayHelper, authorizer] in
            do {
                if enabled {
                    // 安装与卸载一致：先用 Touch ID（登录密码回退）验证本机身份，
                    // 再由 Helper 安装通道按需提权；已有可用 Helper 时全程免密。
                    try await authorizer.authorize(reason: "确认安装 OneBoard 网关 Helper")
                    try await Task.detached(priority: .userInitiated) {
                        try gatewayHelper.installHelper()
                    }.value
                } else {
                    try await authorizer.authorize(reason: "确认卸载 OneBoard 网关 Helper")
                    try await Task.detached(priority: .userInitiated) {
                        try gatewayHelper.uninstallHelper()
                    }.value
                }
                let installed = await Task.detached(priority: .utility) {
                    gatewayHelper.isHelperInstalled()
                }.value
                self.gatewayHelperInstalled = installed
                self.statusMessage = installed ? "网关免密 Helper 已启用" : "网关免密 Helper 已卸载"
                self.errorMessage = nil
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            } catch {
                let installed = await Task.detached(priority: .utility) {
                    gatewayHelper.isHelperInstalled()
                }.value
                self.gatewayHelperInstalled = installed
                self.errorMessage = error.localizedDescription
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
            // 系统授权弹窗会夺走应用焦点；无论成败都把设置页拉回前台，避免页面看似被关闭。
            SettingsWindowManager.shared.bringToFront()
        }
    }

    private func setPermission(_ kind: OneBoardPermissionKind, enabled: Bool) {
        activePermissionOperation = kind
        defer { activePermissionOperation = nil }

        if enabled {
            permissionRequestingKind = kind
            permissions.showPermissionGuide(for: kind)
            refresh()
            schedulePermissionRefresh()
            return
        }

        guard confirmsDisablePermission(kind) else {
            refresh()
            return
        }

        do {
            try permissions.resetAuthorization(for: kind)
            statusMessage = "\(kind.title)授权已关闭"
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        // 打开系统设置让用户确认撤销结果
        PermissionManager.shared.openPrivacySetting(for: kind)
        refresh()
        schedulePermissionRefresh()
        NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
    }

    private func schedulePermissionRefresh() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            refresh()
            permissionRequestingKind = nil
            NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
        }
    }

    private static func confirmDisablePermission(_ kind: OneBoardPermissionKind) -> Bool {
        let alert = NSAlert()
        alert.messageText = "关闭\(kind.title)授权？"
        alert.informativeText = "OneBoard 将自动撤销该授权。需要重新使用相关功能时，可以再次打开开关并在系统设置中确认。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "关闭授权")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
