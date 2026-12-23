import AppKit
import Foundation
import LaunchAtLogin
import LocalAuthentication

protocol SystemPermissionProviding {
    var hasAccessibilityPermission: Bool { get }
    var hasScreenRecordingPermission: Bool { get }
    var hasFullDiskAccessPermission: Bool { get }
    var hasCalendarPermission: Bool { get }
    var hasRemindersPermission: Bool { get }
    var hasFinderExtensionEnabled: Bool { get }
    func checkFinderExtensionEnabled() -> Bool
    func checkAppManagementPermission() -> Bool?
    func checkFolderPreviewExtensionEnabled() -> Bool
    func checkBrowserAutomationStatus() -> (grantedNames: [String], hasDenied: Bool)
    func checkScreenRecordingFromTCCIfReadable() -> Bool?
    func checkCalendarFromTCCIfReadable() -> Bool?
    func checkRemindersFromTCCIfReadable() -> Bool?
    func markScreenRecordingGrantedInSession()
    func markCalendarGrantedInSession()
    func markRemindersGrantedInSession()
    func syncStoredPermissionStates()
    func requestCalendarAccess() async -> Bool
    func requestRemindersAccess() async -> Bool
    func openPrivacySetting(for kind: OneBoardPermissionKind)
    func hasNotificationPermission() async -> Bool
    func requestNotificationAccess() async -> Bool
    func showPermissionGuide(for kind: OneBoardPermissionKind)
    func resetAuthorization(for kind: OneBoardPermissionKind) throws
}

extension SystemPermissionProviding {
    var hasFullDiskAccessPermission: Bool { false }
    var hasFinderExtensionEnabled: Bool { false }
    func checkFinderExtensionEnabled() -> Bool { hasFinderExtensionEnabled }
    func checkAppManagementPermission() -> Bool? { nil }
    func checkFolderPreviewExtensionEnabled() -> Bool { false }
    func checkBrowserAutomationStatus() -> (grantedNames: [String], hasDenied: Bool) { ([], false) }
    func checkScreenRecordingFromTCCIfReadable() -> Bool? { nil }
    func checkCalendarFromTCCIfReadable() -> Bool? { nil }
    func checkRemindersFromTCCIfReadable() -> Bool? { nil }
    func markScreenRecordingGrantedInSession() {}
    func markCalendarGrantedInSession() {}
    func markRemindersGrantedInSession() {}
    func syncStoredPermissionStates() {}
    func requestCalendarAccess() async -> Bool { false }
    func requestRemindersAccess() async -> Bool { false }
    func openPrivacySetting(for kind: OneBoardPermissionKind) {}
    func requestNotificationAccess() async -> Bool { await hasNotificationPermission() }
}

enum GatewayHelperOperation: Equatable {
    case installing
    case uninstalling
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

struct PluginUninstallerHelperStatusProvider: GatewayHelperStatusProviding {
    func isHelperInstalled() -> Bool {
        let fm = FileManager.default
        let helperPath = "/usr/local/bin/oneboard-uninstaller-helper"
        let sudoersPath = "/etc/sudoers.d/oneboard-uninstaller"
        guard fm.isExecutableFile(atPath: helperPath),
              fm.fileExists(atPath: sudoersPath),
              let script = try? String(contentsOfFile: helperPath, encoding: .utf8),
              script.contains("ONEBOARD_UNINSTALLER_HELPER_VERSION=1") else {
            return false
        }
        return ProcessRunner.run(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", "-l", helperPath],
            timeout: 2
        ).exitCode == 0
    }

    func installHelper() throws {
        try runAsyncHelperAction("installHelperAsync", defaultError: "安装应用清理 Helper 失败", timeout: 95)
    }

    func uninstallHelper() throws {
        try runAsyncHelperAction("uninstallHelperAsync", defaultError: "卸载应用清理 Helper 失败", timeout: 30)
    }

    private func runAsyncHelperAction(_ action: String, defaultError: String, timeout: TimeInterval) throws {
        final class ActionState: @unchecked Sendable {
            private let lock = NSLock()
            var errorMessage: String?
            var finished = false
            func finish(error: String?) -> Bool {
                lock.withLock {
                    guard !finished else { return false }
                    finished = true
                    errorMessage = error
                    return true
                }
            }
            func currentError() -> String? { lock.withLock { errorMessage } }
        }

        let state = ActionState()
        let sem = DispatchSemaphore(value: 0)
        let observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardUninstallerHelperOperationDidFinish"),
            object: nil,
            queue: nil
        ) { notification in
            let errorText = (notification.userInfo?["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if state.finish(error: (errorText?.isEmpty == false) ? errorText : nil) {
                sem.signal()
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        Task { @MainActor in
            if InstalledPluginStore.shared.performAction(forPluginID: OneBoardPluginID.appUninstaller, action: action) != "ok" {
                if state.finish(error: "\(defaultError)（应用卸载插件未加载，请重新安装或重启应用）") {
                    sem.signal()
                }
            }
        }

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            throw NSError(domain: "OneBoardUninstallerHelper", code: -1, userInfo: [NSLocalizedDescriptionKey: "\(defaultError)（操作超时）"])
        }
        if let err = state.currentError() {
            throw NSError(domain: "OneBoardUninstallerHelper", code: -2, userInfo: [NSLocalizedDescriptionKey: err])
        }
    }
}

struct PluginGatewayHelperStatusProvider: GatewayHelperStatusProviding {
    private struct Receipt: Decodable {
        let ok: Bool?
        let async: Bool?
        let requestID: String?
        let error: String?

        var message: String? {
            guard let text = error?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
    }

    func isHelperInstalled() -> Bool {
        let fm = FileManager.default
        let helperPath = "/usr/local/bin/oneboard-gateway-helper"
        let sudoersPath = "/etc/sudoers.d/oneboard-gateway"
        let allowedIPsPath = "/etc/oneboard-gateway-allowed-ips.conf"
        guard fm.isExecutableFile(atPath: helperPath),
              fm.fileExists(atPath: sudoersPath),
              fm.fileExists(atPath: allowedIPsPath),
              let script = try? String(contentsOfFile: helperPath, encoding: .utf8),
              script.contains("ONEBOARD_GATEWAY_HELPER_VERSION=4") else {
            return false
        }
        return ProcessRunner.run(
            executablePath: "/usr/bin/sudo",
            arguments: ["-n", "-l", helperPath],
            timeout: 2
        ).exitCode == 0
    }

    func installHelper() throws {
        try runAsyncHelperAction(
            "installHelperAsync",
            fallbackSyncAction: "installHelper",
            defaultError: "安装网关 Helper 失败",
            timeout: 95
        )
    }

    func uninstallHelper() throws {
        try runAsyncHelperAction(
            "uninstallHelperAsync",
            fallbackSyncAction: "uninstallHelper",
            defaultError: "卸载网关 Helper 失败",
            timeout: 30
        )
    }

    private func runAsyncHelperAction(
        _ asyncAction: String,
        fallbackSyncAction: String,
        defaultError: String,
        timeout: TimeInterval
    ) throws {
        final class ActionState: @unchecked Sendable {
            private let lock = NSLock()
            var errorMessage: String?
            var finished = false

            func finish(error: String?) -> Bool {
                lock.withLock {
                    guard !finished else { return false }
                    finished = true
                    errorMessage = error
                    return true
                }
            }

            func currentError() -> String? {
                lock.withLock { errorMessage }
            }
        }

        let requestID = UUID().uuidString
        let state = ActionState()
        let sem = DispatchSemaphore(value: 0)
        let notificationName = Notification.Name("OneBoardGatewayHelperOperationDidFinish")
        let observer = NotificationCenter.default.addObserver(
            forName: notificationName,
            object: nil,
            queue: nil
        ) { notification in
            guard let info = notification.userInfo,
                  (info["requestID"] as? String) == requestID else { return }
            let ok = (info["ok"] as? Bool) ?? false
            let errorText = (info["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedError = ok ? nil : ((errorText?.isEmpty == false) ? errorText : defaultError)
            if state.finish(error: resolvedError) {
                sem.signal()
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let payloadJSON: String? = {
            guard let data = try? JSONSerialization.data(withJSONObject: ["requestID": requestID]),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            return json
        }()

        Task { @MainActor in
            if let raw = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.gateway,
                action: asyncAction,
                payloadJSON: payloadJSON
            ) {
                let receipt = try? JSONDecoder().decode(Receipt.self, from: Data(raw.utf8))
                // 只有没有实现异步动作的旧插件返回 nil。收到坏回执时不能再执行一次安装或卸载。
                if receipt?.async != true || receipt?.ok == false ||
                    (receipt?.requestID != nil && receipt?.requestID != requestID) {
                    if state.finish(error: receipt?.message ?? defaultError) { sem.signal() }
                }
                return
            }

            var syncError: String?
            if let raw = InstalledPluginStore.shared.performAction(
                forPluginID: OneBoardPluginID.gateway,
                action: fallbackSyncAction
            ) {
                let receipt = try? JSONDecoder().decode(Receipt.self, from: Data(raw.utf8))
                if receipt?.ok != true { syncError = receipt?.message ?? defaultError }
            } else {
                syncError = "\(defaultError)（网关插件未加载，请重新安装或重启应用）"
            }
            if state.finish(error: syncError) {
                sem.signal()
            }
        }

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            throw NSError(
                domain: "com.oneboard.gateway",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "操作等待超时，请重试"]
            )
        }
        if let errorMessage = state.currentError() {
            throw NSError(
                domain: "com.oneboard.gateway",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: errorMessage]
            )
        }
    }
}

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
    @Published private(set) var gatewayHelperOperation: GatewayHelperOperation? = nil
    @Published private(set) var uninstallerHelperInstalled = false
    @Published private(set) var uninstallerHelperOperation: GatewayHelperOperation? = nil
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var activePermissionOperation: OneBoardPermissionKind?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    /// 当前正在请求的权限（UI 用于显示 spinner）
    @Published private(set) var permissionRequestingKind: OneBoardPermissionKind?

    private let permissions: SystemPermissionProviding
    private let gatewayHelper: GatewayHelperStatusProviding
    private let uninstallerHelper: GatewayHelperStatusProviding
    private let launchAtLogin: LaunchAtLoginProviding
    private let authorizer: SensitiveOperationAuthorizing
    private let confirmsDisablePermission: @MainActor (OneBoardPermissionKind) -> Bool
    private var refreshTask: Task<Void, Never>?
    private var needsAnotherProbe = false
    private var debouncedRefreshTask: Task<Void, Never>?
    private var uninstallerHelperObserver: NSObjectProtocol?

    init(
        permissions: SystemPermissionProviding = PermissionManager.shared,
        gatewayHelper: GatewayHelperStatusProviding = PluginGatewayHelperStatusProvider(),
        uninstallerHelper: GatewayHelperStatusProviding = PluginUninstallerHelperStatusProvider(),
        launchAtLogin: LaunchAtLoginProviding = DefaultLaunchAtLoginProvider(),
        authorizer: SensitiveOperationAuthorizing = SensitiveOperationAuthorizer(),
        confirmsDisablePermission: @escaping @MainActor (OneBoardPermissionKind) -> Bool = SystemCapabilityViewModel.confirmDisablePermission
    ) {
        self.permissions = permissions
        self.gatewayHelper = gatewayHelper
        self.uninstallerHelper = uninstallerHelper
        self.launchAtLogin = launchAtLogin
        self.authorizer = authorizer
        self.confirmsDisablePermission = confirmsDisablePermission
        uninstallerHelperObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardUninstallerHelperStateDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedRefresh(delayMs: 50)
            }
        }
        refresh()
    }

    func scheduleDebouncedRefresh(delayMs: UInt64 = 150) {
        debouncedRefreshTask?.cancel()
        debouncedRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            guard !Task.isCancelled, let self else { return }
            self.debouncedRefreshTask = nil
            self.refresh()
        }
    }

    func refresh() {
        debouncedRefreshTask?.cancel()
        debouncedRefreshTask = nil

        assignIfChanged(\.accessibilityGranted, permissions.hasAccessibilityPermission)
        assignIfChanged(\.screenRecordingGranted, permissions.hasScreenRecordingPermission)
        assignIfChanged(\.fullDiskAccessGranted, permissions.hasFullDiskAccessPermission)
        assignIfChanged(\.calendarGranted, permissions.hasCalendarPermission)
        assignIfChanged(\.remindersGranted, permissions.hasRemindersPermission)
        assignIfChanged(\.launchAtLoginEnabled, launchAtLogin.isEnabled)
        if permissionRequestingKind != nil,
           activePermissionOperation == nil,
           !PermissionGuideWindowManager.shared.hasActiveFlow {
            permissionRequestingKind = nil
        }
        permissions.syncStoredPermissionStates()
        scheduleProbes()
    }

    private func scheduleProbes() {
        // 已进入系统的同步查询无法随外层任务取消。合并同轮请求，探测中发生的刷新再补读一次。
        guard refreshTask == nil else {
            needsAnotherProbe = true
            return
        }
        refreshTask = Task { [weak self, permissions, gatewayHelper, uninstallerHelper] in
            guard self != nil else { return }
            self?.needsAnotherProbe = false
            defer { self?.finishProbes() }
            async let installedTask = Task.detached(priority: .utility) {
                gatewayHelper.isHelperInstalled()
            }.value
            async let uninstallerInstalledTask = Task.detached(priority: .utility) {
                uninstallerHelper.isHelperInstalled()
            }.value
            async let finderExtensionTask = Task.detached(priority: .utility) {
                permissions.checkFinderExtensionEnabled()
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
            let (installed, uninstallerInstalled, finderExt, appMgmt, folderPreview, automation) = await (installedTask, uninstallerInstalledTask, finderExtensionTask, appManagementTask, folderPreviewTask, automationTask)
            guard self?.needsAnotherProbe == false else { return }
            let granted = await permissions.hasNotificationPermission()
            guard self?.needsAnotherProbe == false else { return }
            let tccScreenRecording: Bool? = await Task.detached(priority: .utility) {
                permissions.checkScreenRecordingFromTCCIfReadable()
            }.value
            let tccCalendar: Bool? = await Task.detached(priority: .utility) {
                permissions.checkCalendarFromTCCIfReadable()
            }.value
            let tccReminders: Bool? = await Task.detached(priority: .utility) {
                permissions.checkRemindersFromTCCIfReadable()
            }.value
            await MainActor.run {
                guard let self, !self.needsAnotherProbe else { return }
                if tccScreenRecording == true {
                    permissions.markScreenRecordingGrantedInSession()
                    self.assignIfChanged(\.screenRecordingGranted, true)
                }
                if tccCalendar == true {
                    permissions.markCalendarGrantedInSession()
                    self.assignIfChanged(\.calendarGranted, true)
                }
                if tccReminders == true {
                    permissions.markRemindersGrantedInSession()
                    self.assignIfChanged(\.remindersGranted, true)
                }
                self.assignIfChanged(\.gatewayHelperInstalled, installed)
                self.assignIfChanged(\.uninstallerHelperInstalled, uninstallerInstalled)
                self.assignIfChanged(\.finderExtensionEnabled, finderExt)
                self.assignIfChanged(\.appManagementGranted, appMgmt)
                self.assignIfChanged(\.folderPreviewEnabled, folderPreview)
                self.assignIfChanged(\.browserAutomationGrantedNames, automation.grantedNames)
                self.assignIfChanged(\.browserAutomationHasDenied, automation.hasDenied)
                self.assignIfChanged(\.notificationGranted, granted)
                UserDefaults.standard.set(granted, forKey: Constants.UserDefaultsKeys.notificationPermissionEnabled)
                permissions.syncStoredPermissionStates()
                if self.permissionRequestingKind != nil,
                   self.activePermissionOperation == nil,
                   !PermissionGuideWindowManager.shared.hasActiveFlow {
                    self.permissionRequestingKind = nil
                }
            }
        }
    }

    private func finishProbes() {
        refreshTask = nil
        if needsAnotherProbe { scheduleProbes() }
    }

    private func assignIfChanged<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<SystemCapabilityViewModel, Value>, _ newValue: Value) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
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
            WindowSessionCoordinator.shared.beginPermissionFlow()
            activePermissionOperation = .notifications
            permissionRequestingKind = .notifications
            Task { @MainActor in
                let granted = await permissions.requestNotificationAccess()
                if granted {
                    assignIfChanged(\.notificationGranted, true)
                    UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.notificationPermissionEnabled)
                    InstalledPluginStore.shared.broadcastEvent(topic: "capability.changed")
                    NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
                    WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
                    permissionRequestingKind = nil
                } else {
                    permissions.showPermissionGuide(for: .notifications)
                }
                activePermissionOperation = nil
                refresh()
            }
            return
        }
        setPermission(.notifications, enabled: false)
    }

    func setCalendarEnabled(_ enabled: Bool) {
        if enabled {
            WindowSessionCoordinator.shared.beginPermissionFlow()
            activePermissionOperation = .calendar
            permissionRequestingKind = .calendar
            Task { @MainActor in
                let granted = await permissions.requestCalendarAccess()
                if granted {
                    assignIfChanged(\.calendarGranted, true)
                    UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
                    InstalledPluginStore.shared.broadcastEvent(topic: "capability.changed")
                    NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
                    WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
                    permissionRequestingKind = nil
                } else {
                    UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
                    permissions.showPermissionGuide(for: .calendar)
                }
                activePermissionOperation = nil
                refresh()
            }
            return
        }
        setPermission(.calendar, enabled: false)
    }

    func setRemindersEnabled(_ enabled: Bool) {
        if enabled {
            WindowSessionCoordinator.shared.beginPermissionFlow()
            activePermissionOperation = .reminders
            permissionRequestingKind = .reminders
            Task { @MainActor in
                let granted = await permissions.requestRemindersAccess()
                if granted {
                    assignIfChanged(\.remindersGranted, true)
                    UserDefaults.standard.set(true, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
                    InstalledPluginStore.shared.broadcastEvent(topic: "capability.changed")
                    NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
                    WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
                    permissionRequestingKind = nil
                } else {
                    UserDefaults.standard.set(false, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
                    permissions.showPermissionGuide(for: .reminders)
                }
                activePermissionOperation = nil
                refresh()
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
        guard gatewayHelperOperation == nil else { return }
        gatewayHelperOperation = enabled ? .installing : .uninstalling
        errorMessage = nil
        statusMessage = enabled ? "正在安装 OneBoard 网关免密 Helper..." : "正在卸载 OneBoard 网关免密 Helper..."
        WindowSessionCoordinator.shared.beginPermissionFlow()
        Task { [gatewayHelper, authorizer] in
            defer {
                self.gatewayHelperOperation = nil
                WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
            }
            do {
                if enabled {
                    // 安装需写入系统受保护目录，osascript 已会触发系统管理员授权弹窗，不再重复前置 Touch ID。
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
                self.assignIfChanged(\.gatewayHelperInstalled, installed)
                self.statusMessage = installed ? "网关免密 Helper 已启用" : "网关免密 Helper 已卸载"
                self.errorMessage = nil
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            } catch {
                let installed = await Task.detached(priority: .utility) {
                    gatewayHelper.isHelperInstalled()
                }.value
                self.assignIfChanged(\.gatewayHelperInstalled, installed)
                if Self.isUserCancellation(error) {
                    self.statusMessage = nil
                    self.errorMessage = nil
                } else {
                    self.errorMessage = error.localizedDescription
                }
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
        }
    }

    func setUninstallerHelperEnabled(_ enabled: Bool) {
        guard uninstallerHelperOperation == nil else { return }
        uninstallerHelperOperation = enabled ? .installing : .uninstalling
        errorMessage = nil
        statusMessage = enabled ? "正在安装 OneBoard 应用清理 Helper..." : "正在卸载 OneBoard 应用清理 Helper..."
        WindowSessionCoordinator.shared.beginPermissionFlow()
        Task { [uninstallerHelper, authorizer] in
            defer {
                self.uninstallerHelperOperation = nil
                WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
            }
            do {
                if enabled {
                    try await Task.detached(priority: .userInitiated) {
                        try uninstallerHelper.installHelper()
                    }.value
                } else {
                    try await authorizer.authorize(reason: "确认卸载 OneBoard 应用清理 Helper")
                    try await Task.detached(priority: .userInitiated) {
                        try uninstallerHelper.uninstallHelper()
                    }.value
                }
                let installed = await Task.detached(priority: .utility) {
                    uninstallerHelper.isHelperInstalled()
                }.value
                self.assignIfChanged(\.uninstallerHelperInstalled, installed)
                self.statusMessage = installed ? "应用清理 Helper 已启用" : "应用清理 Helper 已卸载"
                self.errorMessage = nil
                NotificationCenter.default.post(name: Notification.Name("OneBoardUninstallerHelperStateDidChange"), object: nil)
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            } catch {
                let installed = await Task.detached(priority: .utility) {
                    uninstallerHelper.isHelperInstalled()
                }.value
                self.assignIfChanged(\.uninstallerHelperInstalled, installed)
                if Self.isUserCancellation(error) {
                    self.statusMessage = nil
                    self.errorMessage = nil
                } else {
                    self.errorMessage = error.localizedDescription
                }
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
        }
    }

    private static func isUserCancellation(_ error: Error) -> Bool {
        if let authError = error as? SensitiveOperationAuthorizationError, authError == .cancelled {
            return true
        }
        if let laError = error as? LAError,
           [.userCancel, .appCancel, .systemCancel].contains(laError.code) {
            return true
        }
        let message = error.localizedDescription
        return message.contains("User canceled")
            || message.contains("(-128)")
            || message.contains("已取消")
    }

    private func setPermission(_ kind: OneBoardPermissionKind, enabled: Bool) {
        activePermissionOperation = kind
        defer { activePermissionOperation = nil }

        if enabled {
            permissionRequestingKind = kind
            permissions.showPermissionGuide(for: kind)
            refresh()
            return
        }

        guard confirmsDisablePermission(kind) else {
            refresh()
            return
        }

        let permissions = self.permissions
        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try permissions.resetAuthorization(for: kind)
                }.value
                statusMessage = "\(kind.title)授权已关闭"
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            permissions.openPrivacySetting(for: kind)
            refresh()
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
