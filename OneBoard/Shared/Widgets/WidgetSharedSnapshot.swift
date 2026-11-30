import Foundation

struct WidgetBatteryDevice: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let kindRaw: String
    let percent: Int
    let isCharging: Bool
    let detailText: String?
    let sourceLabel: String
}

struct WidgetBatterySnapshot: Codable, Equatable, Sendable {
    let devices: [WidgetBatteryDevice]
    let uptimeText: String
    let updatedAt: Date

    /// 只包含小组件实际绘制的内容，忽略 `updatedAt`，用于判断是否需要请求 WidgetKit 重载。
    var displaySignature: String {
        let devicePart = devices.map {
            [$0.id, $0.name, $0.kindRaw, String($0.percent), $0.isCharging ? "1" : "0", $0.detailText ?? "", $0.sourceLabel]
                .map { $0.replacingOccurrences(of: "\u{1F}", with: " ") }
                .joined(separator: "\u{1F}")
        }.joined(separator: "\u{1E}")
        return devicePart + "\u{1D}" + uptimeText
    }
}

struct WidgetQuotaRingItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String
    let percent: Int
    let isDisabled: Bool
    let resetText: String?
}

struct WidgetQuotaVendorItem: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let vendorKey: String
    let vendorTitle: String
    let accountTitle: String
    let isActive: Bool
    let rings: [WidgetQuotaRingItem]
    let badgeText: String?
    let balanceText: String?
}

struct WidgetQuotaSnapshot: Codable, Equatable, Sendable {
    let items: [WidgetQuotaVendorItem]
    let updatedAt: Date

    /// 只包含小组件实际绘制的内容，忽略 `updatedAt`，用于判断是否需要请求 WidgetKit 重载。
    var displaySignature: String {
        items.map { item in
            let rings = item.rings.map {
                [$0.id, $0.label, String($0.percent), $0.isDisabled ? "1" : "0", $0.resetText ?? ""]
                    .joined(separator: "\u{1F}")
            }.joined(separator: "\u{1E}")
            return [
                item.id, item.vendorKey, item.vendorTitle, item.accountTitle,
                item.isActive ? "1" : "0", item.badgeText ?? "", item.balanceText ?? "", rings
            ].joined(separator: "\u{1F}")
        }.joined(separator: "\u{1D}")
    }
}

enum WidgetSnapshotStore {
    static let appGroupID = "2P7R7KYFWG.com.oneboard.mac.widgets"
    static let batteryFileName = "widget_battery_snapshot.json"
    static let quotaFileName = "widget_quota_snapshot.json"

    private static var containerDirectory: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return url
        }
        // 非沙盒主应用在本地签名下 containerURL 可能返回 nil，直接回退到标准 Group Containers 目录。
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/\(appGroupID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }

    static func saveBattery(_ snapshot: WidgetBatterySnapshot) {
        save(snapshot, fileName: batteryFileName)
    }

    static func loadBattery() -> WidgetBatterySnapshot? {
        load(WidgetBatterySnapshot.self, fileName: batteryFileName)
    }

    static func saveQuota(_ snapshot: WidgetQuotaSnapshot) {
        save(snapshot, fileName: quotaFileName)
    }

    static func loadQuota() -> WidgetQuotaSnapshot? {
        load(WidgetQuotaSnapshot.self, fileName: quotaFileName)
    }

    private static func save<T: Encodable>(_ value: T, fileName: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        let dir = containerDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
    }

    private static func load<T: Decodable>(_ type: T.Type, fileName: String) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let url = containerDirectory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode(type, from: data) else {
            return nil
        }
        return decoded
    }
}
