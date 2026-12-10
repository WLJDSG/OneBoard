import GRDB
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

final class AppleRemindersSyncTests: XCTestCase {
    private actor MockRemindersBridgeState {
        var lists: [AppleReminderListInfo] = [
            AppleReminderListInfo(id: "list-default", title: "提醒事项", colorHex: "#007AFF"),
            AppleReminderListInfo(id: "list-study", title: "学习", colorHex: "#34C759"),
            AppleReminderListInfo(id: "list-fun", title: "娱乐", colorHex: "#FF9500"),
        ]
        var records: [String: AppleReminderRecord] = [:]
        var deletedIdentifiers: [String] = []
        var nextID = 1

        func createOrUpdate(todo: TodoItem) -> AppleReminderRecord {
            let identifier = todo.reminderIdentifier ?? "rem-\(nextID)"
            if todo.reminderIdentifier == nil {
                nextID += 1
            }
            let targetList = lists.first(where: { $0.id == todo.listIdentifier }) ?? lists.first
            let record = AppleReminderRecord(
                identifier: identifier,
                title: todo.text,
                priority: todo.priority,
                dueDate: todo.dueDate,
                isCompleted: todo.isCompleted,
                completionDate: todo.completedAt,
                listIdentifier: targetList?.id ?? todo.listIdentifier,
                listName: targetList?.title ?? todo.listName,
                listColorHex: targetList?.colorHex ?? todo.listColorHex
            )
            records[identifier] = record
            return record
        }

        func delete(identifier: String) {
            deletedIdentifiers.append(identifier)
            records.removeValue(forKey: identifier)
        }

        func fetchAllIncomplete(listIdentifiers: Set<String>?) -> [AppleReminderRecord] {
            records.values
                .filter { !$0.isCompleted }
                .filter { record in
                    guard let listIdentifiers, !listIdentifiers.isEmpty else { return true }
                    guard let listID = record.listIdentifier else { return false }
                    return listIdentifiers.contains(listID)
                }
                .sorted { $0.identifier < $1.identifier }
        }

        func fetchReminder(identifier: String) -> AppleReminderRecord? {
            records[identifier]
        }

        func seedRemote(_ record: AppleReminderRecord) {
            records[record.identifier] = record
        }
    }

    private final class MockRemindersBridge: AppleRemindersBridge, @unchecked Sendable {
        let state = MockRemindersBridgeState()
        var authorized = true
        var listsSnapshot = [
            AppleReminderListInfo(id: "list-default", title: "提醒事项", colorHex: "#007AFF"),
            AppleReminderListInfo(id: "list-study", title: "学习", colorHex: "#34C759"),
            AppleReminderListInfo(id: "list-fun", title: "娱乐", colorHex: "#FF9500"),
        ]

        var isAuthorized: Bool { authorized }

        func availableLists() -> [AppleReminderListInfo] {
            authorized ? listsSnapshot : []
        }

        func createOrUpdate(todo: TodoItem) async -> AppleReminderRecord? {
            guard authorized else { return nil }
            return await state.createOrUpdate(todo: todo)
        }

        func delete(identifier: String) async {
            guard authorized else { return }
            await state.delete(identifier: identifier)
        }

        func fetchAllIncomplete(listIdentifiers: Set<String>?) async -> [AppleReminderRecord] {
            guard authorized else { return [] }
            return await state.fetchAllIncomplete(listIdentifiers: listIdentifiers)
        }

        func fetchReminder(identifier: String) async -> AppleReminderRecord? {
            guard authorized else { return nil }
            return await state.fetchReminder(identifier: identifier)
        }
    }

    private func makeRepository() throws -> TodoRepository {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try V3_CreateTodoTable.migrate(db)
            try V4_AddTodoSortOrder.migrate(db)
            try V10_AddTodoReminderIdentifier.migrate(db)
            try V11_AddTodoListMetadata.migrate(db)
        }
        return TodoRepository(dbManager: DatabaseManager(queue: queue))
    }

    private func makeDefaults(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defaults.set(true, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
        return defaults
    }

    func testPriorityMappingRoundTripsAcrossEventKitScale() {
        XCTAssertEqual(AppleReminderPriorityMapper.eventKitPriority(from: .high), 1)
        XCTAssertEqual(AppleReminderPriorityMapper.eventKitPriority(from: .medium), 5)
        XCTAssertEqual(AppleReminderPriorityMapper.eventKitPriority(from: .low), 9)
        XCTAssertEqual(AppleReminderPriorityMapper.priority(fromEventKit: 0), .medium)
        XCTAssertEqual(AppleReminderPriorityMapper.priority(fromEventKit: 1), .high)
        XCTAssertEqual(AppleReminderPriorityMapper.priority(fromEventKit: 4), .high)
        XCTAssertEqual(AppleReminderPriorityMapper.priority(fromEventKit: 5), .medium)
        XCTAssertEqual(AppleReminderPriorityMapper.priority(fromEventKit: 6), .low)
        XCTAssertEqual(AppleReminderPriorityMapper.priority(fromEventKit: 9), .low)
    }

    @MainActor
    func testPushCreateUpdateAndDeleteReflectInBridgeAndRepository() async throws {
        let suite = "OneBoard.AppleRemindersSyncTests.\(UUID().uuidString)"
        let defaults = makeDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let repository = try makeRepository()
        let bridge = MockRemindersBridge()
        let syncService = AppleRemindersSyncService(bridge: bridge, defaults: defaults)

        let dueDate = Date(timeIntervalSince1970: 1_800_000_000)
        var item = TodoItem(text: "交水电费", priority: .high, dueDate: dueDate)
        let id = try await repository.insert(item)
        item.id = id

        await syncService.pushCreated(id: id, item: item, repository: repository)
        let afterCreate = try await repository.fetchActive(limit: nil)
        let storedID = try XCTUnwrap(afterCreate.first?.reminderIdentifier)
        let remoteCreated = await bridge.fetchReminder(identifier: storedID)
        XCTAssertEqual(remoteCreated?.title, "交水电费")
        XCTAssertEqual(remoteCreated?.priority, .high)
        XCTAssertEqual(remoteCreated?.isCompleted, false)

        var updated = try XCTUnwrap(afterCreate.first)
        updated.priority = .low
        updated.isCompleted = true
        updated.completedAt = Date(timeIntervalSince1970: 1_800_000_120)
        await syncService.pushUpdated(item: updated, repository: repository)
        let remoteCompleted = await bridge.fetchReminder(identifier: storedID)
        XCTAssertEqual(remoteCompleted?.priority, .low)
        XCTAssertEqual(remoteCompleted?.isCompleted, true)

        await syncService.pushDeleted(reminderIdentifier: storedID)
        let remoteDeleted = await bridge.fetchReminder(identifier: storedID)
        XCTAssertNil(remoteDeleted)
    }

    @MainActor
    func testTwoWaySyncPullsNewRemoteCompletesAndDeletesLocal() async throws {
        let suite = "OneBoard.AppleRemindersSyncTests.\(UUID().uuidString)"
        let defaults = makeDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let repository = try makeRepository()
        let bridge = MockRemindersBridge()
        let syncService = AppleRemindersSyncService(bridge: bridge, defaults: defaults)

        // 本地先创建两条待办（一条将被远端完成，一条将被远端删除）
        let idToComplete = try await repository.insert(TodoItem(text: "买牛奶", priority: .medium, reminderIdentifier: "rem-complete"))
        let idToDelete = try await repository.insert(TodoItem(text: "过期草稿", priority: .low, reminderIdentifier: "rem-delete"))

        let completedDate = Date(timeIntervalSince1970: 1_800_005_000)
        await bridge.state.seedRemote(AppleReminderRecord(
            identifier: "rem-complete",
            title: "买牛奶",
            priority: .medium,
            dueDate: nil,
            isCompleted: true,
            completionDate: completedDate
        ))
        // rem-delete 不存在于 bridge 中，模拟远端已被删除

        // 新增一条仅在手机提醒事项里创建的事项
        await bridge.state.seedRemote(AppleReminderRecord(
            identifier: "rem-from-iphone",
            title: "周报总结",
            priority: .high,
            dueDate: Date(timeIntervalSince1970: 1_800_010_000),
            isCompleted: false,
            completionDate: nil
        ))

        let changed = await syncService.sync(repository: repository)
        XCTAssertTrue(changed)

        let active = try await repository.fetchActive(limit: nil)
        XCTAssertEqual(active.map(\.text), ["周报总结"])
        XCTAssertEqual(active.first?.reminderIdentifier, "rem-from-iphone")
        XCTAssertEqual(active.first?.priority, .high)

        let completed = try await repository.fetchRecentlyCompleted()
        XCTAssertEqual(completed.first?.id, idToComplete)
        XCTAssertEqual(completed.first?.isCompleted, true)

        let deletedLookup = try await repository.fetchByReminderIdentifier("rem-delete")
        XCTAssertNil(deletedLookup)
        _ = idToDelete
    }

    @MainActor
    func testSyncPreservesAndUpdatesReminderListMetadata() async throws {
        let suite = "OneBoard.AppleRemindersSyncTests.\(UUID().uuidString)"
        let defaults = makeDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let repository = try makeRepository()
        let bridge = MockRemindersBridge()
        let syncService = AppleRemindersSyncService(bridge: bridge, defaults: defaults)

        await bridge.state.seedRemote(AppleReminderRecord(
            identifier: "rem-study",
            title: "学习计算机组成原理",
            priority: .medium,
            dueDate: nil,
            isCompleted: false,
            completionDate: nil,
            listIdentifier: "list-study",
            listName: "学习",
            listColorHex: "#34C759"
        ))

        _ = await syncService.sync(repository: repository)
        let firstRecord = try await repository.fetchByReminderIdentifier("rem-study")
        let first = try XCTUnwrap(firstRecord)
        XCTAssertEqual(first.listIdentifier, "list-study")
        XCTAssertEqual(first.listName, "学习")
        XCTAssertEqual(first.listColorHex, "#34C759")

        // 远端将条目移动到另一个列表
        await bridge.state.seedRemote(AppleReminderRecord(
            identifier: "rem-study",
            title: "学习计算机组成原理",
            priority: .medium,
            dueDate: nil,
            isCompleted: false,
            completionDate: nil,
            listIdentifier: "list-default",
            listName: "提醒事项",
            listColorHex: "#007AFF"
        ))

        let updated = await syncService.sync(repository: repository)
        XCTAssertTrue(updated)
        let movedRecord = try await repository.fetchByReminderIdentifier("rem-study")
        let moved = try XCTUnwrap(movedRecord)
        XCTAssertEqual(moved.listIdentifier, "list-default")
        XCTAssertEqual(moved.listName, "提醒事项")
        XCTAssertEqual(moved.listColorHex, "#007AFF")
    }

    @MainActor
    func testSyncedListFilterOnlyPullsSelectedListsAndDoesNotDeleteUncheckedRemote() async throws {
        let suite = "OneBoard.AppleRemindersSyncTests.\(UUID().uuidString)"
        let defaults = makeDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let repository = try makeRepository()
        let bridge = MockRemindersBridge()
        let syncService = AppleRemindersSyncService(bridge: bridge, defaults: defaults)

        await bridge.state.seedRemote(AppleReminderRecord(
            identifier: "rem-study",
            title: "学习电路知识",
            priority: .medium,
            dueDate: nil,
            isCompleted: false,
            completionDate: nil,
            listIdentifier: "list-study",
            listName: "学习",
            listColorHex: "#34C759"
        ))
        await bridge.state.seedRemote(AppleReminderRecord(
            identifier: "rem-fun",
            title: "绝命毒师",
            priority: .low,
            dueDate: nil,
            isCompleted: false,
            completionDate: nil,
            listIdentifier: "list-fun",
            listName: "娱乐",
            listColorHex: "#FF9500"
        ))

        // 先全量同步
        _ = await syncService.sync(repository: repository)
        var active = try await repository.fetchActive(limit: nil)
        XCTAssertEqual(Set(active.map(\.text)), ["学习电路知识", "绝命毒师"])

        // 取消勾选“娱乐”，仅保留“学习”
        syncService.setSyncedListIDs(["list-study"])
        let changed = await syncService.sync(repository: repository)
        XCTAssertTrue(changed)

        active = try await repository.fetchActive(limit: nil)
        XCTAssertEqual(active.map(\.text), ["学习电路知识"])

        // 验证绝对没有调用 bridge.delete，系统端仍保留“绝命毒师”
        let deletedIDs = await bridge.state.deletedIdentifiers
        XCTAssertTrue(deletedIDs.isEmpty)
        let stillInSystem = await bridge.fetchReminder(identifier: "rem-fun")
        XCTAssertNotNil(stillInSystem)
    }

    @MainActor
    func testPushCreatedUsesExplicitOrDefaultListAndWritesBackMetadata() async throws {
        let suite = "OneBoard.AppleRemindersSyncTests.\(UUID().uuidString)"
        let defaults = makeDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let repository = try makeRepository()
        let bridge = MockRemindersBridge()
        let syncService = AppleRemindersSyncService(bridge: bridge, defaults: defaults)
        syncService.setDefaultListID("list-study")

        // 1. 未显式指定列表时，使用默认列表 list-study
        var defaultItem = TodoItem(text: "复习高数")
        let defaultID = try await repository.insert(defaultItem)
        defaultItem.id = defaultID
        await syncService.pushCreated(id: defaultID, item: defaultItem, repository: repository)

        // 2. 显式指定娱乐列表 list-fun
        var explicitItem = TodoItem(text: "看电影", listIdentifier: "list-fun", listName: "娱乐", listColorHex: "#FF9500")
        let explicitID = try await repository.insert(explicitItem)
        explicitItem.id = explicitID
        await syncService.pushCreated(id: explicitID, item: explicitItem, repository: repository)

        let active = try await repository.fetchActive(limit: nil)
        let savedDefault = try XCTUnwrap(active.first(where: { $0.id == defaultID }))
        XCTAssertEqual(savedDefault.listIdentifier, "list-study")
        XCTAssertEqual(savedDefault.listName, "学习")
        XCTAssertEqual(savedDefault.listColorHex, "#34C759")

        let savedExplicit = try XCTUnwrap(active.first(where: { $0.id == explicitID }))
        XCTAssertEqual(savedExplicit.listIdentifier, "list-fun")
        XCTAssertEqual(savedExplicit.listName, "娱乐")
        XCTAssertEqual(savedExplicit.listColorHex, "#FF9500")
    }
}
