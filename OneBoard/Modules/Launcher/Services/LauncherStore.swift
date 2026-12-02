import Foundation
import GRDB

/// 启动台布局与命令面板使用频次持久化，同时将布局同步镜像至 `PrivateDataRepository` 以便 iCloud 配置备份。
final class LauncherStore: @unchecked Sendable {
    static let shared = LauncherStore()
    static let cloudStateKey = "launcher.layout"

    private let dbManager: DatabaseManager
    private let privateRepository: PrivateDataRepository
    private let persistQueue = DispatchQueue(label: "com.oneboard.launcher.persist", qos: .utility)

    init(
        dbManager: DatabaseManager = .shared,
        privateRepository: PrivateDataRepository = .shared
    ) {
        self.dbManager = dbManager
        self.privateRepository = privateRepository
    }

    static func migrate(_ db: Database) throws {
        try db.create(table: "launcher_layout_state") { t in
            t.column("id", .integer).primaryKey()
            t.column("payload_json", .text).notNull()
            t.column("updated_at", .double).notNull()
        }
        try db.create(table: "launcher_usage_stats") { t in
            t.column("item_id", .text).primaryKey()
            t.column("use_count", .integer).notNull()
            t.column("last_used_at", .double).notNull()
        }
    }

    func loadLayout() throws -> LaunchpadLayoutState? {
        let queue = try dbManager.queue
        let jsonString = try queue.read { db in
            try String.fetchOne(db, sql: "SELECT payload_json FROM launcher_layout_state WHERE id = 1")
        }
        if let jsonString,
           let data = jsonString.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(LaunchpadLayoutState.self, from: data) {
            return decoded
        }
        if let cloudData = try? privateRepository.loadState(key: Self.cloudStateKey),
           let decoded = try? JSONDecoder().decode(LaunchpadLayoutState.self, from: cloudData) {
            return decoded
        }
        return nil
    }

    func saveLayout(_ layout: LaunchpadLayoutState, syncToCloud: Bool = true) throws {
        let data = try JSONEncoder().encode(layout)
        guard let jsonString = String(data: data, encoding: .utf8) else { return }
        let now = Date().timeIntervalSince1970
        let queue = try dbManager.queue
        try queue.write { db in
            try db.execute(
                sql: """
                INSERT INTO launcher_layout_state (id, payload_json, updated_at)
                VALUES (1, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    payload_json = excluded.payload_json,
                    updated_at = excluded.updated_at
                """,
                arguments: [jsonString, now]
            )
        }
        if syncToCloud {
            try? privateRepository.saveState(data, key: Self.cloudStateKey)
        }
    }

    func saveLayoutAsync(
        _ layout: LaunchpadLayoutState,
        syncToCloud: Bool = true,
        completion: (@Sendable () -> Void)? = nil
    ) {
        persistQueue.async { [self] in
            try? self.saveLayout(layout, syncToCloud: syncToCloud)
            completion?()
        }
    }

    func restoreLayoutFromCloudIfAvailable() throws -> LaunchpadLayoutState? {
        guard let cloudData = try privateRepository.loadState(key: Self.cloudStateKey),
              let decoded = try? JSONDecoder().decode(LaunchpadLayoutState.self, from: cloudData) else {
            return nil
        }
        try saveLayout(decoded, syncToCloud: false)
        return decoded
    }

    func recordUsage(itemID: String, at date: Date = Date()) {
        guard let queue = try? dbManager.queue else { return }
        let timestamp = date.timeIntervalSince1970
        try? queue.write { db in
            try db.execute(
                sql: """
                INSERT INTO launcher_usage_stats (item_id, use_count, last_used_at)
                VALUES (?, 1, ?)
                ON CONFLICT(item_id) DO UPDATE SET
                    use_count = launcher_usage_stats.use_count + 1,
                    last_used_at = excluded.last_used_at
                """,
                arguments: [itemID, timestamp]
            )
        }
    }

    func usageMap() -> [String: LauncherUsageRecord] {
        guard let queue = try? dbManager.queue else { return [:] }
        let rows = (try? queue.read { db in
            try Row.fetchAll(db, sql: "SELECT item_id, use_count, last_used_at FROM launcher_usage_stats")
        }) ?? []
        var result: [String: LauncherUsageRecord] = [:]
        for row in rows {
            guard let id: String = row["item_id"],
                  let count: Int = row["use_count"],
                  let ts: Double = row["last_used_at"] else { continue }
            result[id] = LauncherUsageRecord(itemID: id, useCount: count, lastUsedAt: Date(timeIntervalSince1970: ts))
        }
        return result
    }

    /// 协调磁盘扫描到的本机应用与已保存的启动台分页布局：
    /// - 首次初始化：自动将「实用工具」应用归入默认文件夹，其余按每页容量分页；
    /// - 增量同步：移除已卸载应用（空文件夹自动解散），新安装应用追加到末页（满则新开页）。
    static func reconcileLayout(
        _ existing: LaunchpadLayoutState?,
        apps: [InstalledAppEntry],
        columns: Int = LaunchpadLayoutState.defaultColumns,
        rows: Int = LaunchpadLayoutState.defaultRows
    ) -> LaunchpadLayoutState {
        let availableIDs = Set(apps.map(\.bundleID))

        guard var state = existing else {
            let utilities = apps.filter(\.isUtility).map(\.bundleID)
            let regular = apps.filter { !$0.isUtility }.map { LaunchpadItem.app(bundleID: $0.bundleID) }
            var allItems = regular
            if !utilities.isEmpty {
                allItems.append(.folder(LaunchpadFolder(name: L10n.tr("实用工具"), appBundleIDs: utilities)))
            }
            var initial = LaunchpadLayoutState(pages: [], hiddenBundleIDs: [], columns: columns, rows: rows)
            initial.pages = paginate(items: allItems, perPage: initial.itemsPerPage)
            return initial
        }

        state.columns = columns
        state.rows = rows
        state.hiddenBundleIDs = state.hiddenBundleIDs.intersection(availableIDs)

        var placedIDs = Set<String>()
        var cleanedPages: [[LaunchpadItem]] = []

        for page in state.pages {
            var cleanedPage: [LaunchpadItem] = []
            for item in page {
                switch item {
                case .app(let bundleID):
                    guard availableIDs.contains(bundleID),
                          !state.hiddenBundleIDs.contains(bundleID),
                          placedIDs.insert(bundleID).inserted else { continue }
                    cleanedPage.append(.app(bundleID: bundleID))
                case .folder(var folder):
                    folder.appBundleIDs = folder.appBundleIDs.filter {
                        availableIDs.contains($0) && !state.hiddenBundleIDs.contains($0) && placedIDs.insert($0).inserted
                    }
                    if folder.appBundleIDs.count == 1, let single = folder.appBundleIDs.first {
                        cleanedPage.append(.app(bundleID: single))
                    } else if !folder.appBundleIDs.isEmpty {
                        cleanedPage.append(.folder(folder))
                    }
                }
            }
            if !cleanedPage.isEmpty {
                cleanedPages.append(cleanedPage)
            }
        }

        let newApps = apps
            .filter { !placedIDs.contains($0.bundleID) && !state.hiddenBundleIDs.contains($0.bundleID) }
            .map { LaunchpadItem.app(bundleID: $0.bundleID) }

        let perPage = state.itemsPerPage
        for item in newApps {
            if let lastIndex = cleanedPages.indices.last, cleanedPages[lastIndex].count < perPage {
                cleanedPages[lastIndex].append(item)
            } else {
                cleanedPages.append([item])
            }
        }

        if cleanedPages.isEmpty {
            cleanedPages = [[]]
        }
        state.pages = cleanedPages
        return state
    }

    static func paginate(items: [LaunchpadItem], perPage: Int) -> [[LaunchpadItem]] {
        let cap = max(1, perPage)
        guard !items.isEmpty else { return [[]] }
        var pages: [[LaunchpadItem]] = []
        var idx = 0
        while idx < items.count {
            let end = min(items.count, idx + cap)
            pages.append(Array(items[idx..<end]))
            idx = end
        }
        return pages
    }
}
