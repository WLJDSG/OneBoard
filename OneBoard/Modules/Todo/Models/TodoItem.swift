import Foundation
import GRDB
import SwiftUI

/// 优先级
enum Priority: String, Codable, CaseIterable {
    case high = "high"
    case medium = "medium"
    case low = "low"

    /// 排序权重（数字越小越靠前）
    var sortOrder: Int {
        switch self {
        case .high:   return 0
        case .medium: return 1
        case .low:    return 2
        }
    }

    /// 显示名称
    var displayName: String {
        switch self {
        case .high:   return L10n.tr("高")
        case .medium: return L10n.tr("中")
        case .low:    return L10n.tr("低")
        }
    }

    /// 对应颜色
    var color: Color {
        switch self {
        case .high:   return .red
        case .medium: return .orange
        case .low:    return .gray
        }
    }
}

/// 待办事项模型
struct TodoItem: Codable, Identifiable {
    var id: Int64?
    var text: String
    var isCompleted: Bool
    var priority: Priority
    var sortOrder: Int
    var sourceAppBundleId: String?
    var dueDate: Date?
    var completedAt: Date?
    var createdAt: Date
    var reminderIdentifier: String? = nil
    var listIdentifier: String? = nil
    var listName: String? = nil
    var listColorHex: String? = nil

    // MARK: - Computed Properties

    /// 所属列表对应的颜色（解析 #RRGGBB）
    var listColor: Color? {
        Self.color(fromHex: listColorHex)
    }

    /// 供界面分组与筛选使用的稳定分组键
    var groupKey: String {
        if let listIdentifier, !listIdentifier.isEmpty {
            return "list:\(listIdentifier)"
        }
        if let listName, !listName.isEmpty {
            return "name:\(listName)"
        }
        return "__ungrouped__"
    }

    static func color(fromHex hexString: String?) -> Color? {
        guard let hex = hexString?.trimmingCharacters(in: .whitespacesAndNewlines),
              hex.count == 7, hex.hasPrefix("#"),
              let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    /// 是否已过期（未完成且截止日期已过）
    var isOverdue: Bool {
        guard !isCompleted, let dueDate else { return false }
        return dueDate < Date()
    }

    /// 来源应用显示名称
    var sourceAppName: String? {
        guard let bundleId = sourceAppBundleId else { return nil }
        // 常见应用映射
        let knownApps: [String: String] = [
            "com.apple.Safari": "Safari",
            "com.google.Chrome": "Chrome",
            "com.microsoft.VSCode": "VS Code",
            "com.microsoft.Word": "Word",
            "com.microsoft.Excel": "Excel",
            "com.apple.Notes": "备忘录",
            "com.apple.mail": "邮件",
            "com.apple.iChat": "信息",
            "com.tencent.WeWorkMac": "企业微信",
            "com.tencent.xinWeChat": "微信",
        ]
        if let name = knownApps[bundleId] { return name }
        // 从 Bundle ID 最后一段提取
        return bundleId.components(separatedBy: ".").last
    }

    // MARK: - Initialization

    init(
        id: Int64? = nil,
        text: String,
        isCompleted: Bool = false,
        priority: Priority = .medium,
        sortOrder: Int = 0,
        sourceAppBundleId: String? = nil,
        dueDate: Date? = nil,
        completedAt: Date? = nil,
        createdAt: Date = Date(),
        reminderIdentifier: String? = nil,
        listIdentifier: String? = nil,
        listName: String? = nil,
        listColorHex: String? = nil
    ) {
        self.id = id
        self.text = text
        self.isCompleted = isCompleted
        self.priority = priority
        self.sortOrder = sortOrder
        self.sourceAppBundleId = sourceAppBundleId
        self.dueDate = dueDate
        self.completedAt = completedAt
        self.createdAt = createdAt
        self.reminderIdentifier = reminderIdentifier
        self.listIdentifier = listIdentifier
        self.listName = listName
        self.listColorHex = listColorHex
    }
}

// MARK: - GRDB Record

extension TodoItem: FetchableRecord, PersistableRecord {
    static let databaseTableName = "todos"

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let text = Column(CodingKeys.text)
        static let isCompleted = Column(CodingKeys.isCompleted)
        static let priority = Column(CodingKeys.priority)
        static let sortOrder = Column(CodingKeys.sortOrder)
        static let sourceAppBundleId = Column(CodingKeys.sourceAppBundleId)
        static let dueDate = Column(CodingKeys.dueDate)
        static let completedAt = Column(CodingKeys.completedAt)
        static let createdAt = Column(CodingKeys.createdAt)
        static let reminderIdentifier = Column(CodingKeys.reminderIdentifier)
        static let listIdentifier = Column(CodingKeys.listIdentifier)
        static let listName = Column(CodingKeys.listName)
        static let listColorHex = Column(CodingKeys.listColorHex)
    }
}
