import AppKit
import Foundation
import OneBoardCore

// MARK: - 系统托管能力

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
