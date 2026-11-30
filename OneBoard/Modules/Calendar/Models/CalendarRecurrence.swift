import Foundation

/// 日程重复频率；写入系统日历时转换为 EventKit recurrence rule。
enum CalendarRecurrence: String, CaseIterable, Identifiable, Codable {
    case none
    case daily
    case weekly
    case monthly
    case yearly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return L10n.tr("不重复")
        case .daily: return L10n.tr("每天")
        case .weekly: return L10n.tr("每周")
        case .monthly: return L10n.tr("每月")
        case .yearly: return L10n.tr("每年")
        }
    }
}
