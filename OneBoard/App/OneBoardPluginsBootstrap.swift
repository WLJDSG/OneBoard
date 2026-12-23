import AppKit
import EventKit
import Foundation
import OneBoardCore
import OneBoardDesignSystem
import WidgetKit

/// 宿主微内核插件总装配入口：集中注册核心能力、内置可开关模块描述符、生命周期回调与外部插件加载。
@MainActor
enum OneBoardPluginsBootstrap {
    private static var pluginsChangeObserver: NSObjectProtocol?

    static func registerAll() {
        let registry = FeaturePluginRegistry.shared
        registry.register([
            CoreAIHooksPlugin.self,
        ])
        registerBuiltinModuleDescriptors(into: registry)
        installGlobalSyncObserver()
        InstalledPluginStore.shared.hostBridge = OneBoardPluginHostBridge(
            readClipboard: {
                NSPasteboard.general.string(forType: .string) ?? ""
            },
            writeClipboard: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            sendNotification: { title, body in
                AppLogger.app.info("[PluginNotify] \(title): \(body)")
            }
        )
        InstalledPluginStore.shared.nativeHostContext = OneBoardNativeHostContextAdapter.shared
        NotificationCenter.default.addObserver(
            forName: Notification.Name("OneBoardExternalThemePluginDidChange"),
            object: nil,
            queue: .main
        ) { notification in
            guard let info = notification.userInfo,
                  let pluginID = info["pluginID"] as? String,
                  let active = info["active"] as? Bool else { return }
            let dirPath = info["directoryURL"] as? String
            let themeEntry = info["themeEntry"] as? String ?? "theme.json"
            MainActor.assumeIsolated {
                if active, let dirPath {
                    OneBoardThemeManager.shared.registerExternalThemePlugin(
                        pluginID: pluginID,
                        directoryURL: URL(fileURLWithPath: dirPath),
                        themeEntry: themeEntry
                    )
                } else {
                    OneBoardThemeManager.shared.unregisterExternalThemePlugin(pluginID: pluginID)
                }
            }
        }
        let isSafeMode = NSEvent.modifierFlags.contains(.option)
            || ProcessInfo.processInfo.arguments.contains("--safe-mode")
        InstalledPluginStore.shared.bootstrap(safeMode: isSafeMode)
    }

    private static func installGlobalSyncObserver() {
        guard pluginsChangeObserver == nil else { return }
        pluginsChangeObserver = NotificationCenter.default.addObserver(
            forName: .oneBoardPluginsDidChange,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                QuickLaunchBindings.register(forceScreenshotSync: true)
                SystemCapabilityViewModel.shared.refresh()
            }
        }
    }

    private static func registerBuiltinModuleDescriptors(into registry: FeaturePluginRegistry) {
        // MARK: - 微内核本体（不可关闭）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.updates,
                displayName: L10n.tr("软件更新"),
                summary: L10n.tr("应用版本检查与自动更新服务"),
                category: .core,
                systemImage: "arrow.down.circle.fill",
                isCore: true
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.cloudSync,
                displayName: L10n.tr("数据与备份"),
                summary: L10n.tr("本机存储管理与 iCloud 端到端加密备份"),
                category: .core,
                systemImage: "externaldrive.badge.icloud",
                isCore: true
            )
        )

        // MARK: - 日常工具（官方插件，可开关与卸载）
        // 注：剪贴板（com.oneboard.plugin.clipboard）、截图/OCR/翻译/录屏（com.oneboard.plugin.screenshot）、
        // 文本与密码工具（com.oneboard.plugin.text-tools）、待办（com.oneboard.plugin.todo）、日历（com.oneboard.plugin.calendar）均已抽离至仓库根 Plugins/ 按需下载。

        // MARK: - 系统增强（官方插件，可开关与卸载）
        // 注：文件暂存（com.oneboard.plugin.file-staging）已抽离至仓库根 Plugins/ 按需下载。
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.finderEnhancements,
                displayName: L10n.tr("访达增强"),
                summary: L10n.tr("访达右键新建文件、打开终端、复制路径与文件夹预览"),
                highlights: [
                    L10n.tr("访达右键一键新建 Markdown、代码或自定义模板文件"),
                    L10n.tr("在当前目录快速打开 Terminal / iTerm2 / Warp / Ghostty"),
                    L10n.tr("按空格键直接渲染格式化文档并统计文件夹空间占用"),
                ],
                usageSteps: [
                    L10n.tr("在「授权」页开启「访达扩展」与「文件夹预览」"),
                    L10n.tr("在访达空白处右键即可新建文件、打开终端或复制路径"),
                    L10n.tr("在访达选中文件夹或 Markdown/JSON 等文档按 Space 预览"),
                ],
                category: .systemEnhancement,
                systemImage: "tray.full.fill",
                systemPermissions: [
                    .init(kind: .finderExtension, isRequired: false, reason: "访达右键菜单扩展"),
                    .init(kind: .folderPreview, isRequired: false, reason: "空格预览文件夹内容"),
                ]
            )
        )
        // 注：启动器与手势（com.oneboard.plugin.launcher）、鼠标滚动（com.oneboard.plugin.mouse-scrolling）与 Mac 状态（com.oneboard.plugin.system-status）已抽离至仓库根 Plugins/ 按需下载。
        // 注：网关（com.oneboard.plugin.gateway）与应用卸载残留清理（com.oneboard.plugin.app-uninstaller）均已抽离至仓库根 Plugins/ 按需下载。

        // 注：AI 模型与账号中心（com.oneboard.plugin.ai-hub）已抽离至仓库根 Plugins/ 按需下载。
        // 注：本地知识库与屏幕记忆（com.oneboard.plugin.local-intelligence）及网络抓包（com.oneboard.plugin.network-capture）均已抽离至仓库根 Plugins/ 按需下载。
    }
}

private enum CoreAIHooksPlugin: OneBoardFeaturePlugin {
    static let pluginID = OneBoardPluginID.coreAIHooks
    static let displayName = "AI 能力与语义模型装配"

    static var descriptor: OneBoardPluginDescriptor {
        OneBoardPluginDescriptor(
            id: pluginID,
            displayName: displayName,
            category: .core,
            systemImage: "cpu",
            isCore: true
        )
    }

    @MainActor
    static func configure(registry: FeaturePluginRegistry) {
        OneBoardModuleHooksBootstrap.registerAll()
    }
}

final class OneBoardNativeHostContextAdapter: NSObject, OneBoardPluginHostContext, @unchecked Sendable {
    static let shared = OneBoardNativeHostContextAdapter()

    func localize(_ key: String) -> String {
        L10n.tr(key)
    }

    func allowsBackgroundImageAnalysis() -> Bool {
        let resources = ResourceManager.shared
        return !resources.power.isLowPowerMode && resources.memory.pressureLevel == .normal
            && resources.taskScheduler.pendingCount < resources.taskScheduler.capacity
    }

    func hasFullDiskAccess() -> Bool {
        OneBoardModuleHooks.hasFullDiskAccessPermission()
    }

    @MainActor
    func openFullDiskAccessSettings() {
        OneBoardModuleHooks.openFullDiskAccessSettings()
    }

    func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    @MainActor
    func promptAccessibilityPermission() {
        OneBoardModuleHooks.promptAccessibilityPermission()
    }

    func hasScreenRecordingPermission() -> Bool {
        PermissionManager.shared.hasScreenRecordingPermission
    }

    @MainActor
    func openScreenRecordingSettings() {
        PermissionManager.shared.promptScreenRecordingPermission()
    }

    @MainActor
    func readClipboardString() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }

    @MainActor
    func writeClipboardString(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    func openSettings(tab: String) {
        let pageID = tab == "remoteDesktop" ? SettingsView.remoteSettingsID : tab
        if pageID.hasPrefix("plugin:"), pageID != SettingsView.themePageID {
            guard InstalledPluginStore.shared.activePluginSettingsPages().contains(where: {
                SettingsPageDescriptor.pluginPageID(pluginID: $0.pluginID, pageID: $0.page.id) == pageID
            }) else { return }
            SettingsWindowManager.shared.show(pageID: pageID)
            return
        }
        SettingsWindowManager.shared.show(selectedTab: SettingsTab.resolve(tab))
    }

    func completeAI(
        selection: String,
        prompt: String,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) {
        completeAIWithAttachments(
            selection: selection,
            prompt: prompt,
            attachmentsJSON: nil,
            bypassProxy: bypassProxy,
            completion: completion
        )
    }

    func log(level: String, message: String) {
        AppLogger.app.info("[NativePlugin/\(level)] \(message)")
    }

    func pluginDataDirectory(for pluginID: String) -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = appSupport.appendingPathComponent("OneBoard/PluginData/\(pluginID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }

    @MainActor
    func isPluginEnabled(_ pluginID: String) -> Bool {
        FeaturePluginRegistry.shared.isActive(pluginID)
    }

    @MainActor
    func performPluginAction(pluginID: String, action: String, payloadJSON: String?) -> String? {
        InstalledPluginStore.shared.performAction(forPluginID: pluginID, action: action, payloadJSON: payloadJSON)
    }

    @MainActor
    func publishEvent(topic: String, payloadJSON: String?) {
        if topic == "shortcuts.refresh" {
            QuickLaunchBindings.register(forceScreenshotSync: true)
        }
        InstalledPluginStore.shared.broadcastEvent(topic: topic, payloadJSON: payloadJSON)
    }

    @MainActor
    func reloadWidgets() {
        WidgetSnapshotPublisher.shared.handleExternalSnapshotChange()
    }

    func readSelectedText(completion: @escaping @Sendable (String?) -> Void) {
        Task {
            let text = await OneBoardModuleHooks.readSelectedText()
            completion(text)
        }
    }

    func completeAIWithAttachments(
        selection: String,
        prompt: String,
        attachmentsJSON: String?,
        bypassProxy: Bool,
        completion: @escaping @Sendable (String?, String?) -> Void
    ) {
        Task { @MainActor in
            let handled = InstalledPluginStore.shared.completeAIAsync(
                forPluginID: OneBoardPluginID.aiHub,
                selection: selection,
                prompt: prompt,
                attachmentsJSON: attachmentsJSON,
                bypassProxy: bypassProxy,
                completion: completion
            )
            if !handled {
                completion(nil, L10n.tr("请先在插件市场安装并启用「AI 模型与账号中心」插件"))
            }
        }
    }

    func hasCalendarPermission() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        return status == .fullAccess || status == .authorized
    }

    func hasRemindersPermission() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        return status == .fullAccess || status == .authorized
    }

    func requestCalendarAccess(completion: @escaping @Sendable (Bool) -> Void) {
        let status = EKEventStore.authorizationStatus(for: .event)
        switch status {
        case .fullAccess, .authorized:
            Task { @MainActor in
                SystemCapabilityViewModel.shared.refresh()
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
            completion(true)
        case .notDetermined:
            Task {
                await MainActor.run { WindowSessionCoordinator.shared.beginPermissionFlow() }
                let granted = await PermissionManager.shared.requestCalendarAccess()
                await MainActor.run {
                    SystemCapabilityViewModel.shared.refresh()
                    NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
                    WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
                }
                completion(granted)
            }
        default:
            Task { @MainActor in
                PermissionManager.shared.promptPermission(.calendar)
            }
            completion(false)
        }
    }

    func requestRemindersAccess(completion: @escaping @Sendable (Bool) -> Void) {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .fullAccess, .authorized:
            Task { @MainActor in
                SystemCapabilityViewModel.shared.refresh()
                NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
            }
            completion(true)
        case .notDetermined:
            Task {
                await MainActor.run { WindowSessionCoordinator.shared.beginPermissionFlow() }
                let granted = await PermissionManager.shared.requestRemindersAccess()
                await MainActor.run {
                    SystemCapabilityViewModel.shared.refresh()
                    NotificationCenter.default.post(name: .systemCapabilityStatusDidChange, object: nil)
                    WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: true)
                }
                completion(granted)
            }
        default:
            Task { @MainActor in
                PermissionManager.shared.promptPermission(.reminders)
            }
            completion(false)
        }
    }

    func hasNotificationPermission(completion: @escaping @Sendable (Bool) -> Void) {
        Task {
            let granted = await PermissionManager.shared.hasNotificationPermission()
            completion(granted)
        }
    }

    func hasAutomationPermission() -> Bool {
        !PermissionManager.shared.checkBrowserAutomationStatus().grantedNames.isEmpty
    }

    @MainActor
    func openPermissionSettings(_ kind: String) {
        switch kind {
        case "accessibility":
            PermissionManager.shared.openPrivacySetting(for: .accessibility)
        case "screenRecording":
            PermissionManager.shared.openPrivacySetting(for: .screenRecording)
        case "notifications":
            PermissionManager.shared.openPrivacySetting(for: .notifications)
        case "location":
            LocationAuthorization.shared.openSettings()
        case "calendar":
            PermissionManager.shared.openPrivacySetting(for: .calendar)
        case "reminders":
            PermissionManager.shared.openPrivacySetting(for: .reminders)
        case "fullDiskAccess":
            PermissionManager.shared.openFullDiskAccessSettings()
        case "automation":
            PermissionManager.shared.openAutomationSettings()
        case "finderExtension":
            PermissionManager.shared.openFinderExtensionSetting()
        default:
            break
        }
    }

    @MainActor
    func currentThemeJSON() -> String? {
        OneBoardThemeManager.shared.serializedEffectiveThemeJSON()
    }

    @MainActor
    func listThemesJSON() -> String? {
        struct Payload: Codable {
            let activeThemeID: String
            let themes: [OneBoardThemeDefinition]
        }
        let manager = OneBoardThemeManager.shared
        let payload = Payload(activeThemeID: manager.activeThemeID, themes: manager.availableThemes)
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @MainActor
    func selectTheme(id: String) -> Bool {
        let manager = OneBoardThemeManager.shared
        guard manager.availableThemes.contains(where: { $0.id == id }) else { return false }
        manager.selectTheme(id: id)
        return true
    }

    @MainActor
    func importThemeAtPath(_ path: String) -> String? {
        do {
            let theme = try OneBoardThemeManager.shared.importTheme(from: URL(fileURLWithPath: path))
            let resp: [String: Any] = ["ok": true, "id": theme.id, "name": theme.name]
            if let data = try? JSONSerialization.data(withJSONObject: resp) {
                return String(data: data, encoding: .utf8)
            }
            return "{\"ok\":true}"
        } catch {
            let resp: [String: Any] = ["ok": false, "error": error.localizedDescription]
            if let data = try? JSONSerialization.data(withJSONObject: resp) {
                return String(data: data, encoding: .utf8)
            }
            return "{\"ok\":false}"
        }
    }

    @MainActor
    func exportTheme(id: String?, toPath: String) -> String? {
        do {
            try OneBoardThemeManager.shared.exportThemePackage(themeID: id, to: URL(fileURLWithPath: toPath))
            return "{\"ok\":true}"
        } catch {
            let resp: [String: Any] = ["ok": false, "error": error.localizedDescription]
            if let data = try? JSONSerialization.data(withJSONObject: resp) {
                return String(data: data, encoding: .utf8)
            }
            return "{\"ok\":false}"
        }
    }

    @MainActor
    func deleteCustomTheme(id: String) -> Bool {
        do {
            try OneBoardThemeManager.shared.deleteCustomTheme(id: id)
            return true
        } catch {
            return false
        }
    }

    @MainActor
    func openThemesDirectory() {
        OneBoardThemeManager.shared.openThemesDirectory()
    }

    @MainActor
    func reloadCustomThemes() {
        OneBoardThemeManager.shared.reloadCustomThemes()
    }

    @MainActor
    func setLiveThemeCanvasEnabled(_ enabled: Bool) {
        NotificationCenter.default.post(
            name: .oneBoardLiveThemeCanvasToggle,
            object: nil,
            userInfo: ["enabled": enabled]
        )
    }

    @MainActor
    func isLiveThemeCanvasSelecting() -> Bool {
        OneBoardThemeManager.shared.isLiveCanvasSelecting
    }

    @MainActor
    func resolveThemeIconImage(targetID: String, size: Double) -> NSImage? {
        OneBoardThemeManager.shared.renderCustomIconImage(for: targetID, size: CGFloat(size))
    }

    @MainActor
    func loadThemeAssetImage(relativePath: String) -> NSImage? {
        OneBoardThemeManager.shared.loadAssetImage(relativePath: relativePath)
    }

    @MainActor
    func registerManagedWindow(_ window: NSWindow, role: String, windowID: String, dismissHandler: (() -> Void)?) {
        let resolvedRole = OneBoardWindowRole(rawValue: role) ?? .persistent
        WindowSessionCoordinator.shared.register(
            window: window,
            role: resolvedRole,
            windowID: windowID,
            dismissHandler: dismissHandler
        )
    }

    @MainActor
    func unregisterManagedWindow(_ window: NSWindow) {
        WindowSessionCoordinator.shared.unregister(window: window)
    }

    @MainActor
    func updateManagedWindowRole(_ window: NSWindow, role: String) {
        let resolvedRole = OneBoardWindowRole(rawValue: role) ?? .persistent
        WindowSessionCoordinator.shared.updateRole(window: window, role: resolvedRole)
    }

    @MainActor
    func beginWindowPresentation(_ window: NSWindow, role: String, activateApp: Bool) {
        let resolvedRole = OneBoardWindowRole(rawValue: role) ?? .persistent
        WindowSessionCoordinator.shared.beginPresentation(for: window, role: resolvedRole, activateApp: activateApp)
    }

    @MainActor
    func endWindowPresentation(_ window: NSWindow, restoreFocus: Bool) {
        WindowSessionCoordinator.shared.endPresentation(for: window, restoreFocus: restoreFocus)
    }

    @MainActor
    func syncDockActivationPolicy() {
        WindowSessionCoordinator.shared.syncDockActivationPolicy()
    }

    @MainActor
    func beginPermissionFlow(_ originWindow: NSWindow?) {
        WindowSessionCoordinator.shared.beginPermissionFlow(explicitOrigin: originWindow)
    }

    @MainActor
    func completePermissionFlow(_ restoreOrigin: Bool) {
        WindowSessionCoordinator.shared.completePermissionFlow(restoreOrigin: restoreOrigin)
    }
}
