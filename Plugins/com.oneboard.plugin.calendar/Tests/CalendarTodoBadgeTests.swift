import XCTest
import SwiftUI
import AppKit
import GRDB
import Combine
@testable import OneBoardKit
@testable import OneBoardPersistence

final class CalendarTodoBadgeTests: XCTestCase {
    func testBadgeHidesZeroAndCapsOnlyAbove99() {
        XCTAssertNil(CalendarTodoBadge.label(for: 0))
        XCTAssertNil(CalendarTodoBadge.label(for: -1))
        XCTAssertEqual(CalendarTodoBadge.label(for: 1), "1")
        XCTAssertEqual(CalendarTodoBadge.label(for: 9), "9")
        XCTAssertEqual(CalendarTodoBadge.label(for: 10), "10")
        XCTAssertEqual(CalendarTodoBadge.label(for: 99), "99")
        XCTAssertEqual(CalendarTodoBadge.label(for: 100), "99+")
        XCTAssertEqual(CalendarTodoBadge.label(for: Int.max), "99+")
    }
}

extension CalendarTodoBadgeTests {
    func testCountsUseLocalDeadlineAndSeparateUnscheduled() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let beforeMidnight = ISO8601DateFormatter().date(from: "2026-09-08T15:59:00Z")!
        let afterMidnight = beforeMidnight.addingTimeInterval(120)
        let snapshot = CalendarTodoSnapshot(items: [
            TodoItem(text: "今天", dueDate: beforeMidnight, createdAt: afterMidnight),
            TodoItem(text: "明天", dueDate: afterMidnight, createdAt: beforeMidnight),
            TodoItem(text: "未安排", createdAt: beforeMidnight),
            TodoItem(text: "已完成", isCompleted: true, dueDate: beforeMidnight),
            TodoItem(text: "已完成未安排", isCompleted: true)
        ], calendar: calendar)
        XCTAssertEqual(snapshot.items(on: beforeMidnight).map(\.text), ["今天"])
        XCTAssertEqual(snapshot.items(on: afterMidnight).map(\.text), ["明天"])
        XCTAssertEqual(snapshot.unscheduled.map(\.text), ["未安排"])
        XCTAssertTrue(snapshot.items(on: beforeMidnight.addingTimeInterval(-86400)).isEmpty)
    }
}


extension CalendarTodoBadgeTests {
    private func repository() throws -> TodoRepository {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try V3_CreateTodoTable.migrate(db)
            try V4_AddTodoSortOrder.migrate(db)
            try V10_AddTodoReminderIdentifier.migrate(db)
            try V11_AddTodoListMetadata.migrate(db)
        }
        return TodoRepository(dbManager: DatabaseManager(queue: queue))
    }

    @MainActor
    func testCalendarCountIsNotTruncatedOrReplacedBySearchAndRefreshesAfterCompletion() async throws {
        let repository = try repository()
        let date = Date()
        var firstID: Int64 = 0
        for index in 0..<205 {
            let id = try await repository.insert(TodoItem(text: "task \(index)", dueDate: date))
            if index == 0 { firstID = id }
        }
        _ = try await repository.insert(TodoItem(text: "unplanned"))
        let model = TodoListViewModel(repository: repository, loadsOnInit: false)
        await model.loadActive()
        XCTAssertEqual(model.activeItems.count, 200)
        XCTAssertEqual(CalendarTodoSnapshot(items: model.calendarItems).items(on: date).count, 205)
        XCTAssertEqual(CalendarTodoSnapshot(items: model.calendarItems).unscheduled.count, 1)
        let found = expectation(description: "search")
        let observer = model.$activeItems.dropFirst().sink { items in
            if items.count == 1 && items.first?.text == "unplanned" { found.fulfill() }
        }
        model.searchQuery = "unplanned"
        model.performSearch()
        await fulfillment(of: [found], timeout: 3)
        observer.cancel()
        XCTAssertEqual(model.calendarItems.count, 206)
        try await repository.markCompleted(id: firstID)
        await model.loadActive()
        XCTAssertEqual(CalendarTodoSnapshot(items: model.calendarItems).items(on: date).count, 204)
    }

    @MainActor
    func testRenderTodoAndCalendarWhenRequested() async throws {
        guard let directory = ProcessInfo.processInfo.environment["ONEBOARD_TODO_RENDER"] else { throw XCTSkip("按需检查待办与日历深浅色") }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let repository = try repository()
        let today = Date()
        _ = try await repository.insert(TodoItem(text: "整理本周项目进度，补充交付说明", priority: .high, dueDate: today.addingTimeInterval(-3600)))
        _ = try await repository.insert(TodoItem(text: "确认周末安排", dueDate: today.addingTimeInterval(86400)))
        _ = try await repository.insert(TodoItem(text: "读完收藏的设计文章"))
        let model = TodoListViewModel(repository: repository, loadsOnInit: false)
        await model.loadActive()
        for dark in [false, true] {
            try render(TodoSlidePanelView(viewModel: model), size: TodoSlidePanelWindowManager.panelSize, dark: dark, path: directory + "/todo-\(dark).png")
        }
        for index in 0..<100 {
            _ = try await repository.insert(TodoItem(text: "日期数量回归 \(index)", dueDate: today))
        }
        await model.loadActive()
        for dark in [false, true] {
            try render(CalendarPanelView(todos: model, showsTodos: true), size: CGSize(width: 960, height: 590), dark: dark, path: directory + "/calendar-\(dark).png")
        }
    }

    @MainActor
    private func render<V: View>(_ view: V, size: CGSize, dark: Bool, path: String) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        hosting.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
