import Foundation

enum DeviceBatteryKind: String, Codable, Sendable, CaseIterable {
    case mac
    case iphone
    case ipad
    case airpods
    case accessory

    var sortPriority: Int {
        switch self {
        case .mac: return 0
        case .iphone: return 1
        case .ipad: return 2
        case .airpods: return 3
        case .accessory: return 4
        }
    }

    var symbolName: String {
        switch self {
        case .mac: return "laptopcomputer"
        case .iphone: return "iphone"
        case .ipad: return "ipad"
        case .airpods: return "airpodspro"
        case .accessory: return "keyboard"
        }
    }

    static func infer(fromRawType raw: String?, name: String) -> DeviceBatteryKind {
        let lower = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerName = name.lowercased()
        if lower == "iphone" || lowerName.contains("iphone") { return .iphone }
        if lower == "ipad" || lowerName.contains("ipad") { return .ipad }
        if lower == "airpods" || lowerName.contains("airpods") || lowerName.contains("beats") { return .airpods }
        if lower == "mac" || lowerName.contains("macbook") || lowerName.contains("imac") || lowerName.contains("mac ") {
            return .mac
        }
        return .accessory
    }
}

enum DeviceBatterySource: String, Codable, Sendable {
    case localMac
    case usb
    case wifi
    case bluetooth
    case iCloud

    /// 数字越小优先级越高：直连来源优于云端缓存。
    var priority: Int {
        switch self {
        case .localMac: return 0
        case .usb: return 1
        case .wifi: return 2
        case .bluetooth: return 3
        case .iCloud: return 4
        }
    }

    var shortLabel: String {
        switch self {
        case .localMac: return L10n.tr("实时")
        case .usb: return "USB"
        case .wifi: return "Wi-Fi"
        case .bluetooth: return L10n.tr("实时")
        case .iCloud: return "iCloud"
        }
    }
}

struct AirPodsBatteryBreakdown: Codable, Equatable, Sendable {
    let left: Int?
    let right: Int?
    let caseLevel: Int?

    var hasAnyValue: Bool {
        left != nil || right != nil || caseLevel != nil
    }

    var summaryText: String {
        var parts: [String] = []
        if let left { parts.append("L \(left)%") }
        if let right { parts.append("R \(right)%") }
        if let caseLevel { parts.append("盒 \(caseLevel)%") }
        return parts.joined(separator: " · ")
    }
}

struct DeviceBatterySnapshot: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: DeviceBatteryKind
    let level: Int
    let isCharging: Bool
    let source: DeviceBatterySource
    let updatedAt: Date
    let airPods: AirPodsBatteryBreakdown?

    init(
        id: String,
        name: String,
        kind: DeviceBatteryKind,
        level: Int,
        isCharging: Bool = false,
        source: DeviceBatterySource,
        updatedAt: Date = Date(),
        airPods: AirPodsBatteryBreakdown? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.level = max(0, min(100, level))
        self.isCharging = isCharging
        self.source = source
        self.updatedAt = updatedAt
        self.airPods = airPods
    }

    /// 直连设备在短暂断连后保留快照，但超过 5 分钟即视为缓存值：
    /// 界面降级显示，低电量提醒也不会基于过期数据触发。
    func isStale(relativeTo now: Date = Date()) -> Bool {
        let elapsed = max(0, now.timeIntervalSince(updatedAt))
        switch source {
        case .localMac:
            return false
        case .iCloud:
            return elapsed > 24 * 3600
        case .usb, .wifi, .bluetooth:
            return elapsed > 5 * 60
        }
    }

    func freshnessLabel(relativeTo now: Date = Date()) -> String {
        let elapsed = max(0, now.timeIntervalSince(updatedAt))
        switch source {
        case .localMac:
            return source.shortLabel
        case .iCloud:
            return ageText(elapsed) ?? L10n.tr("实时")
        case .usb, .wifi:
            guard let age = ageText(elapsed) else { return source.shortLabel }
            return "\(source.shortLabel) · \(age)"
        case .bluetooth:
            guard let age = ageText(elapsed) else { return source.shortLabel }
            return "\(L10n.tr("蓝牙")) · \(age)"
        }
    }

    /// 两分钟内仍视为当前值；超过一天统一显示“超过 1 天”，避免出现无意义的超大数字。
    private func ageText(_ elapsed: TimeInterval) -> String? {
        guard elapsed >= 120 else { return nil }
        if elapsed < 3600 {
            let mins = max(1, Int(elapsed / 60))
            return L10n.format("%@ 分钟前", String(describing: mins))
        }
        if elapsed <= 24 * 3600 {
            let hours = max(1, Int(elapsed / 3600))
            return L10n.format("%@ 小时前", String(describing: hours))
        }
        return L10n.tr("超过 1 天")
    }
}
