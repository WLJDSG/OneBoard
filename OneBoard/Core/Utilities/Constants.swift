import Foundation

/// 应用全局常量
public enum Constants {
    /// 应用名称
    public static let appName = "OneBoard"

    /// 剪贴板轮询间隔（秒）
    public static let pasteboardPollInterval: TimeInterval = 0.5

    /// 默认最大剪贴板条目数
    public static let defaultMaxClipboardItems = 200

    /// 默认保留天数
    public static let defaultRetentionDays = 30

    /// 默认截图/录屏历史保留天数与最大条数
    public static let defaultScreenshotHistoryRetentionDays = 30
    public static let defaultScreenshotHistoryMaxCount = 100

    /// 弹出窗口默认宽度
    public static let popoverWidth: CGFloat = 350
    /// 弹出窗口默认高度
    public static let popoverHeight: CGFloat = 500

    /// 暂存区窗口宽度
    public static let dropZoneWidth: CGFloat = 300
    /// 暂存区窗口高度
    public static let dropZoneHeight: CGFloat = 200

    /// 摇动检测：时间窗口（秒）
    public static let shakeWindowDuration: TimeInterval = 0.5
    /// 摇动检测：最少方向变化次数
    public static let shakeMinDirectionChanges = 3
    /// 摇动检测：最少点数
    public static let shakeMinPositions = 5

    /// 数据库文件名
    public static let databaseFileName = "oneboard.sqlite"

    /// App Group 标识符（主应用与 Finder Sync Extension 通信）
    #if ONEBOARD_MAC_APP_STORE
    public static let appGroupIdentifier = "group.invalid.oneboard.storeprobe.appGroupIdentifier"
    #else
    public static let appGroupIdentifier = "group.com.oneboard.mac"
    #endif

    /// ChatGPT/Codex macOS 桌面 App 标识符
    public static let codexDesktopBundleIdentifier = "com.openai.codex"

    /// Antigravity macOS 桌面 App 标识符
    public static let antigravityDesktopBundleIdentifier = "com.google.antigravity"

    /// WorkBuddy macOS 桌面 App 标识符
    public static let workBuddyDesktopBundleIdentifier = "com.tencent.workbuddy.mac"

    // MARK: - UserDefaults Keys

    public struct UserDefaultsKeys {
        public static let maxClipboardItems = "max_clipboard_items"
        public static let retentionDays = "retention_days"
        public static let screenshotHistoryRetentionDays = "screenshot_history_retention_days" // -1 永久, 7/30/90
        public static let screenshotHistoryMaxCount = "screenshot_history_max_count"           // 50/100/200/500
        public static let launchAtLogin = "launch_at_login"
        public static let ocrServiceType = "ocr_service_type"          // "apple" | "third_party"
        public static let thirdPartyOCRAPIKey = "third_party_ocr_api_key"
        public static let translationServiceType = "translation_service_type"  // "apple" | "google" | "deepseek"
        public static let thirdPartyTranslationAPIKey = "third_party_translation_api_key"
        public static let ocrLanguage = "ocr_language"                  // 默认 "zh-Hans"
        public static let translationSourceLanguage = "translation_source_language" // 默认 ""（自动检测）
        public static let translationTargetLanguage = "translation_target_language" // 默认 "en"
        public static let hasCompletedOnboarding = "has_completed_onboarding"
        public static let accessibilityPermissionEnabled = "accessibility_permission_enabled"
        public static let screenRecordingPermissionEnabled = "screen_recording_permission_enabled"
        public static let notificationPermissionEnabled = "notification_permission_enabled"
        public static let gatewayProfiles = "gateway_profiles"
        public static let codexAccountProfiles = "codex_account_profiles"
        public static let activeCodexAccountID = "active_codex_account_id"
        public static let pendingCodexAccountID = "pending_codex_account_id"
        public static let geminiAccountProfiles = "gemini_account_profiles"
        public static let activeGeminiAccountID = "active_gemini_account_id"
        public static let antigravityCLIQuotaSnapshot = "antigravity_cli_quota_snapshot"
        public static let deepseekAccountProfiles = "deepseek_account_profiles"
        public static let workBuddyAccountProfiles = "workbuddy_account_profiles"
        public static let activeWorkBuddyAccountID = "active_workbuddy_account_id"
        public static let workBuddyAutoCheckinEnabled = "workbuddy_auto_checkin_enabled"
        public static let aiProviderProfiles = "ai_provider_profiles"
        public static let activeCodexProviderID = "active_codex_provider_id"
        public static let activeClaudeProviderID = "active_claude_provider_id"
        public static let activeAntigravityProviderID = "active_antigravity_provider_id"
        public static let activeWorkBuddyProviderID = "active_workbuddy_provider_id"
        public static let selectedSettingsTab = "selected_settings_tab"

        // 待办事项
        public static let todoRetentionDays = "todo_retention_days"          // -1 永久, 7/14/30/90
        public static let todoAutoRetractDelay = "todo_auto_retract_delay"   // 面板自动收起延迟（秒）
        public static let todoShowNotifications = "todo_show_notifications"   // 到期提醒通知
        public static let todoSyncWithAppleReminders = "todo_sync_with_apple_reminders"
        public static let todoSyncedReminderListIDs = "todo.syncedReminderListIDs"
        public static let todoDefaultReminderListID = "todo.defaultReminderListID"

        // Finder 新建文件
        public static let enabledFileTypes = "enabled_file_types"             // 共享 UserDefaults

        // iCloud 与日历
        public static let iCloudSyncEnabled = "icloud_sync_enabled"
        public static let iCloudLastLocalChange = "icloud_last_local_change"
        public static let iCloudLastSync = "icloud_last_sync"
        public static let iCloudIncludeKnowledgeBase = "icloud_include_knowledge_base"
        public static let calendarWeekStart = "calendar_week_start"
        public static let calendarShowInMenuBar = "calendar_show_in_menu_bar"
        public static let calendarSyncWithAppleCalendar = "calendar_sync_with_apple_calendar"
        public static let macStatusShowInMenuBar = "mac_status_show_in_menu_bar"
        public static let deviceBatteryUSBWiFiEnabled = "device_battery_usb_wifi_enabled"
        public static let deviceBatteryLowAlertEnabled = "device_battery_low_alert_enabled"
        public static let deviceBatteryLowAlertThreshold = "device_battery_low_alert_threshold"
        public static let deviceBatteryCachedDevices = "device_battery_cached_devices"
        public static let ocrAIProviderID = "ocr_ai_provider_id"
        public static let webArchiveDirectoryPath = "webArchiveDirectoryPath"

        // 软件更新
        public static let updateAutoCheckEnabled = "update_auto_check_enabled"
        public static let updateLastCheckedAt = "update_last_checked_at"
        public static let updateSkippedVersion = "update_skipped_version"

        // 应用卸载残留清理
        public static let appUninstallerSentinelEnabled = "app_uninstaller_sentinel_enabled"
        public static let appUninstallerIncludeSystemLibrary = "app_uninstaller_include_system_library"
        public static let appUninstallerIgnoredApps = "app_uninstaller_ignored_apps"
    }

    // MARK: - Notification Names

    public struct NotificationNames {
        public static let pasteboardDidChange = "OneBoardPasteboardDidChange"
        public static let shakeGestureDetected = "OneBoardShakeGestureDetected"
        public static let hotkeyShowClipboard = "OneBoardHotkeyShowClipboard"
        public static let hotkeyCaptureScreenshot = "OneBoardHotkeyCaptureScreenshot"
        public static let hotkeyShowFileShelf = "OneBoardHotkeyShowFileShelf"
        public static let configurationDidSync = "OneBoardConfigurationDidSync"
        public static let privateConfigurationDidChange = "OneBoardPrivateConfigurationDidChange"
        public static let willActivateAuxiliaryWindow = "OneBoardWillActivateAuxiliaryWindow"
    }
}

public extension Notification.Name {
    static let oneBoardConfigurationDidSync = Notification.Name(Constants.NotificationNames.configurationDidSync)
    static let oneBoardPrivateConfigurationDidChange = Notification.Name(Constants.NotificationNames.privateConfigurationDidChange)
    static let oneBoardWillActivateAuxiliaryWindow = Notification.Name(Constants.NotificationNames.willActivateAuxiliaryWindow)
}

/// OneBoard 本机数据与缓存路径单一注册表（按 macOS 规范分为持久层、缓存层与扩展共享层）。
public enum AppStoragePaths {
    public static let finderSyncGroupID = Constants.appGroupIdentifier
    #if ONEBOARD_MAC_APP_STORE
    public static let widgetsGroupID = "group.invalid.oneboard.storeprobe.widgetsGroupID"
    #else
    public static let widgetsGroupID = "2P7R7KYFWG.com.oneboard.mac.widgets"
    #endif

    /// 核心持久层根目录：`~/Library/Application Support/OneBoard`
    public static var applicationSupportRoot: URL {
        #if ONEBOARD_MAC_APP_STORE
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OneBoardStore", isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(Constants.appName, isDirectory: true)
        #endif
    }

    public static var databaseFile: URL {
        applicationSupportRoot.appendingPathComponent(Constants.databaseFileName, isDirectory: false)
    }

    public static var screenshotHistoryDir: URL {
        applicationSupportRoot.appendingPathComponent("screenshot_history", isDirectory: true)
    }

    public static var networkCaptureDir: URL {
        applicationSupportRoot.appendingPathComponent("NetworkCapture", isDirectory: true)
    }

    public static var antigravityAccountsDir: URL {
        applicationSupportRoot.appendingPathComponent("antigravity-accounts", isDirectory: true)
    }

    public static var menuBarRecoveryDir: URL {
        applicationSupportRoot.appendingPathComponent("MenuBarRecovery", isDirectory: true)
    }

    /// 回想画面（L1 原图）持久目录：`~/Library/Application Support/OneBoard/ScreenMemory`
    public static var screenMemoryFramesDir: URL {
        applicationSupportRoot.appendingPathComponent("ScreenMemory", isDirectory: true)
    }

    /// 本地 AI 模型持久目录（独立于 .app 包，覆盖/重装自动复用）：`~/Library/Application Support/OneBoard/Models`
    public static var localModelsDir: URL {
        applicationSupportRoot.appendingPathComponent("Models", isDirectory: true)
    }

    /// 本地推理引擎与运行目录（独立于 /Applications，全部自包含在 OneBoard 数据目录）：`~/Library/Application Support/OneBoard/LocalIntelligence`
    public static var localIntelligenceRuntimeDir: URL {
        applicationSupportRoot.appendingPathComponent("LocalIntelligence", isDirectory: true)
    }

    /// 可清理缓存层根目录：`~/Library/Caches/OneBoard`
    public static var cachesRoot: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(Constants.appName, isDirectory: true)
    }

    public static var stagedOutputsDir: URL {
        cachesRoot.appendingPathComponent("StagedOutputs", isDirectory: true)
    }

    public static var updateDownloadsDir: URL {
        cachesRoot.appendingPathComponent("Updates", isDirectory: true)
    }

    public static var singleInstanceLockFile: URL {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.oneboard.mac"
        return cachesRoot.appendingPathComponent("\(bundleID).instance.lock", isDirectory: false)
    }

    /// 桌面小组件 App Group 共享容器目录
    public static var widgetsContainerDir: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: widgetsGroupID) {
            return url
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(widgetsGroupID)", isDirectory: true)
    }
}
