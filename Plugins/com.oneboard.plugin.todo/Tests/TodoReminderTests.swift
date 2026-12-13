import XCTest
import GRDB
import UserNotifications
@testable import OneBoardKit
@testable import OneBoardPersistence

private struct DisabledRemindersBridge: AppleRemindersBridge {
    var isAuthorized: Bool { false }
    func availableLists() -> [AppleReminderListInfo] { [] }
    func createOrUpdate(todo: TodoItem) async -> AppleReminderRecord? { nil }
    func delete(identifier: String) async {}
    func fetchAllIncomplete(listIdentifiers: Set<String>?) async -> [AppleReminderRecord] { [] }
    func fetchReminder(identifier: String) async -> AppleReminderRecord? { nil }
}

final class TodoReminderTests: XCTestCase {
    @MainActor
    private final class Fixture {
        let queue: DatabaseQueue
        let repository: TodoRepository
        let defaults: UserDefaults
        let suiteName = "OneBoard.TodoReminderTests.\(UUID().uuidString)"
        var requests: [String: UNNotificationRequest] = [:]
        var removedIdentifiers: [String] = []
        var submissionError: Error?
        var permissionGranted = true
        var delaysPendingRequests = false
        var pendingRequestCallbacks: [([UNNotificationRequest]) -> Void] = []
        lazy var reminders = TodoReminderService(
            defaults: defaults,
            addRequest: { [unowned self] request, completion in
                if let submissionError { completion(submissionError); return }
                requests[request.identifier] = request
                completion(nil)
            },
            removeRequests: { [unowned self] identifiers in
                removedIdentifiers += identifiers
                identifiers.forEach { requests.removeValue(forKey: $0) }
            },
            pendingRequests: { [unowned self] completion in
                if delaysPendingRequests { pendingRequestCallbacks.append(completion) }
                else { completion(Array(requests.values)) }
            },
            permissionCheck: { [unowned self] in await MainActor.run { permissionGranted } }
        )
        lazy var appleSync = AppleRemindersSyncService(bridge: DisabledRemindersBridge(), defaults: defaults)
        lazy var model = TodoListViewModel(repository: repository, reminderService: reminders, appleRemindersSync: appleSync, loadsOnInit: false)

        init() throws {
            queue = try DatabaseQueue()
            try queue.write { db in
                try V3_CreateTodoTable.migrate(db)
                try V4_AddTodoSortOrder.migrate(db)
                try V10_AddTodoReminderIdentifier.migrate(db)
                try V11_AddTodoListMetadata.migrate(db)
            }
            repository = TodoRepository(dbManager: DatabaseManager(queue: queue))
            defaults = UserDefaults(suiteName: suiteName)!
        }

        deinit { defaults.removePersistentDomain(forName: suiteName) }

        func seed() async throws -> TodoItem {
            let id = try await repository.insert(TodoItem(text: "isolated deadline", dueDate: Date().addingTimeInterval(3600)))
            await model.loadActive()
            let item = try XCTUnwrap(model.calendarItems.first { $0.id == id })
            reminders.scheduleReminder(for: item)
            XCTAssertNotNil(requests["todo-\(id)"])
            return item
        }
    }

    @MainActor
    private func waitUntil(_ predicate: () -> Bool) async {
        for _ in 0..<100 {
            if predicate() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Todo mutation did not finish")
    }

    @MainActor
    func testCompletingTodoCancelsItsPendingReminder() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        fixture.model.toggleComplete(item)
        await waitUntil { fixture.model.calendarItems.isEmpty && fixture.requests["todo-\(item.id!)"] == nil }
        XCTAssertNil(fixture.requests["todo-\(item.id!)"])
        XCTAssertEqual(fixture.removedIdentifiers, ["todo-\(item.id!)"])
        let completed = try await fixture.repository.fetchRecentlyCompleted()
        XCTAssertEqual(completed.first?.id, item.id)
    }

    @MainActor
    func testDeletingTodoCancelsItsPendingReminder() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        fixture.model.delete(item)
        await waitUntil { fixture.model.calendarItems.isEmpty && fixture.requests["todo-\(item.id!)"] == nil }
        XCTAssertNil(fixture.requests["todo-\(item.id!)"])
        XCTAssertEqual(fixture.removedIdentifiers, ["todo-\(item.id!)"])
    }

    @MainActor
    func testClearingDeadlineCancelsItsPendingReminder() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        fixture.model.setDueDate(item, dueDate: nil)
        await waitUntil { fixture.model.calendarItems.first?.dueDate == nil && fixture.requests["todo-\(item.id!)"] == nil }
        XCTAssertNil(fixture.requests["todo-\(item.id!)"])
        XCTAssertEqual(fixture.removedIdentifiers, ["todo-\(item.id!)"])
    }

    @MainActor
    func testChangingDeadlineReplacesTheSameReminderAndKeepsSeconds() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        let dueDate = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 7200)
        fixture.model.setDueDate(item, dueDate: dueDate)
        await waitUntil { fixture.model.calendarItems.first?.dueDate == dueDate && (fixture.requests["todo-\(item.id!)"]?.trigger as? UNCalendarNotificationTrigger)?.dateComponents.hour == Calendar.current.component(.hour, from: dueDate) }
        XCTAssertEqual(fixture.requests.count, 1)
        let request = try XCTUnwrap(fixture.requests["todo-\(item.id!)"])
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual(trigger.dateComponents.second, Calendar.current.component(.second, from: dueDate))
        XCTAssertEqual(trigger.dateComponents.hour, Calendar.current.component(.hour, from: dueDate))
    }

    @MainActor
    func testDisabledNotificationsDoNotSubmitDeadlineOrOverdueReminders() throws {
        let fixture = try Fixture()
        fixture.defaults.set(false, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        let item = TodoItem(id: 7, text: "disabled reminder", dueDate: Date().addingTimeInterval(3600))
        fixture.reminders.scheduleReminder(for: item)
        fixture.reminders.notifyOverdue(items: [item])
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    @MainActor
    func testDisablingRemindersCancelsOnlyTodoRequestsIncludingOverdueBatch() async throws {
        let fixture = try Fixture()
        _ = try await fixture.seed()
        fixture.reminders.notifyOverdue(items: [TodoItem(id: 7, text: "overdue", dueDate: Date().addingTimeInterval(-60))])
        fixture.requests["other-module"] = UNNotificationRequest(identifier: "other-module", content: UNMutableNotificationContent(), trigger: nil)
        fixture.defaults.set(false, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        fixture.reminders.cancelDisabledTodoReminders()
        XCTAssertEqual(Set(fixture.removedIdentifiers), ["todo-1", "todo-overdue-batch"])
        XCTAssertEqual(Array(fixture.requests.keys), ["other-module"])
    }

    @MainActor
    func testInitializingWithSavedDisabledPreferenceCancelsOldTodoRequestsOnly() throws {
        let fixture = try Fixture()
        fixture.requests["todo-42"] = UNNotificationRequest(identifier: "todo-42", content: UNMutableNotificationContent(), trigger: nil)
        fixture.requests["other-module"] = UNNotificationRequest(identifier: "other-module", content: UNMutableNotificationContent(), trigger: nil)
        fixture.defaults.set(false, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        _ = fixture.reminders
        XCTAssertEqual(fixture.removedIdentifiers, ["todo-42"])
        XCTAssertEqual(Array(fixture.requests.keys), ["other-module"])
    }

    @MainActor
    func testReenablingRemindersRestoresOnlyActiveFutureDeadlines() async throws {
        let fixture = try Fixture()
        let future = Date().addingTimeInterval(3600)
        let activeID = try await fixture.repository.insert(TodoItem(text: "active future", dueDate: future))
        _ = try await fixture.repository.insert(TodoItem(text: "completed future", isCompleted: true, dueDate: future, completedAt: Date()))
        _ = try await fixture.repository.insert(TodoItem(text: "past", dueDate: Date().addingTimeInterval(-60)))
        _ = try await fixture.repository.insert(TodoItem(text: "unscheduled"))
        fixture.defaults.set(true, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        await fixture.model.rescheduleActiveReminders()
        XCTAssertEqual(Array(fixture.requests.keys), ["todo-\(activeID)"])
    }

    @MainActor
    func testPermissionDenialDefersRestorationUntilGranted() async throws {
        let fixture = try Fixture()
        let id = try await fixture.repository.insert(TodoItem(text: "await permission", dueDate: Date().addingTimeInterval(3600)))
        fixture.permissionGranted = false
        await fixture.model.rescheduleActiveReminders()
        XCTAssertTrue(fixture.requests.isEmpty)
        fixture.permissionGranted = true
        await fixture.model.rescheduleActiveReminders()
        XCTAssertNotNil(fixture.requests["todo-\(id)"])
    }

    @MainActor
    func testDelayedDisableCallbackDoesNotCancelReenabledReminders() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        let oldRequests = Array(fixture.requests.values)
        fixture.delaysPendingRequests = true
        fixture.defaults.set(false, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        fixture.reminders.cancelDisabledTodoReminders()
        fixture.defaults.set(true, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        await fixture.model.rescheduleActiveReminders()
        let callback = try XCTUnwrap(fixture.pendingRequestCallbacks.first)
        callback(oldRequests)
        XCTAssertNotNil(fixture.requests["todo-\(item.id!)"])
        XCTAssertTrue(fixture.removedIdentifiers.isEmpty)
    }

    @MainActor
    func testDisablingWhileRestorationReadsDatabasePreventsSubmission() async throws {
        let fixture = try Fixture()
        _ = try await fixture.repository.insert(TodoItem(text: "future", dueDate: Date().addingTimeInterval(3600)))
        let queue = fixture.queue
        let started = expectation(description: "database read held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let blocker = Task.detached {
            try queue.read { _ in
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let restore = Task { await fixture.model.rescheduleActiveReminders() }
        await Task.yield()
        fixture.defaults.set(false, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        release.signal()
        await restore.value
        try await blocker.value
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    @MainActor
    func testPastDeadlineDoesNotSubmitAnUnfireableCalendarTrigger() throws {
        let fixture = try Fixture()
        fixture.reminders.scheduleReminder(for: TodoItem(id: 7, text: "past deadline", dueDate: Date().addingTimeInterval(-60)))
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    @MainActor
    func testMovingDeadlineIntoThePastCancelsTheOldFutureReminder() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        let dueDate = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 60)
        fixture.model.setDueDate(item, dueDate: dueDate)
        await waitUntil { fixture.model.calendarItems.first?.dueDate == dueDate && fixture.requests["todo-\(item.id!)"] == nil }
        XCTAssertNil(fixture.requests["todo-\(item.id!)"])
        XCTAssertEqual(fixture.removedIdentifiers, ["todo-\(item.id!)"])
    }

    @MainActor
    func testRestoringCompletedTodoReschedulesItsFutureDeadline() async throws {
        let fixture = try Fixture()
        let id = try await fixture.repository.insert(TodoItem(text: "restore deadline", isCompleted: true, dueDate: Date().addingTimeInterval(3600), completedAt: Date()))
        let completed = try await fixture.repository.fetchRecentlyCompleted()
        let item = try XCTUnwrap(completed.first)
        fixture.model.toggleComplete(item)
        await waitUntil { fixture.model.calendarItems.first?.id == id && fixture.requests["todo-\(id)"] != nil }
        XCTAssertNotNil(fixture.requests["todo-\(id)"])
    }

    @MainActor
    func testFailedDatabaseMutationsKeepTheExistingReminder() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        try fixture.queue.close()
        fixture.model.setDueDate(item, dueDate: nil)
        fixture.model.delete(item)
        fixture.model.toggleComplete(item)
        try? await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertNotNil(fixture.requests["todo-\(item.id!)"])
        XCTAssertTrue(fixture.removedIdentifiers.isEmpty)
        XCTAssertEqual(fixture.model.calendarItems.first?.id, item.id)
    }

    @MainActor
    func testNotificationSubmissionFailureDoesNotUndoSavedDeadline() async throws {
        let fixture = try Fixture()
        let item = try await fixture.seed()
        fixture.submissionError = NSError(domain: "TodoReminderTests", code: 1)
        let dueDate = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) + 7200)
        fixture.model.setDueDate(item, dueDate: dueDate)
        await waitUntil { fixture.model.calendarItems.first?.dueDate == dueDate }
        let saved = try await fixture.repository.fetchActive()
        XCTAssertEqual(saved.first?.dueDate, dueDate)
        XCTAssertNil(fixture.requests["todo-\(item.id!)"], "Submission failure must not leave an obsolete deadline pending")
    }
}
