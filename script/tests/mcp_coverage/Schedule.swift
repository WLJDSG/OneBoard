import AppKit
import EventKit
import Foundation
import UserNotifications

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["calendar": calendar, "schedule": settings, "todo": todo]

    private static func calendar(_ c: Checks) async throws {
        let root = c.home.appendingPathComponent("HolidayFixtures")
        let directory = c.home.appendingPathComponent("verified")
        let data = try Data(contentsOf: root.appendingPathComponent("2027.json"))
        guard let first = HolidayYear.decode(data, year: 2027) else { throw Failure("BUNDLED_YEAR") }
        try c.require(first.days.count == 34 && first.days.values.filter(\.work).count == 5, "verified_year")
        try c.require(HolidayYear.decode(data, year: 2026) == nil &&
                      HolidayYear.decode(Data("{}".utf8), year: 2027) == nil, "invalid_year")
        var cal = Calendar(identifier: .gregorian)
        func date(_ day: Int, _ year: Int = 2027) -> Date {
            cal.date(from: DateComponents(year: year, month: 1, day: day, hour: 12))!
        }
        func info(_ day: Int, _ year: Int = 2027) -> ChineseCalendarInfo {
            .cached(for: date(day, year), calendar: cal)
        }
        for zone in ["Pacific/Kiritimati", "America/Los_Angeles", "Asia/Shanghai"] {
            cal.timeZone = TimeZone(identifier: zone)!
            for start in CalendarWeekStart.allCases {
                let grid = CalendarGrid(calendar: cal, weekStart: start)
                let cells = grid.days(containing: date(2), today: date(17))
                try c.require(cells.count == 42 && cells.filter(\.isInDisplayedMonth).count == 31 &&
                              cells.first { $0.isToday }?.day == 17 &&
                              cal.component(.weekday, from: cells[0].date) == start.calendarFirstWeekday, "month_grid")
            }
            try c.require(info(4, 2026).display(using: [:]).work == true && !info(1).lunar.isEmpty, "offline_lunar")
            try c.require(info(31).display(using: [2027: first]).work == true &&
                          info(1).display(using: [2027: first]).work == false, "time_zone")
        }
        let remote = "https://raw.githubusercontent.com/WLJDSG/OneBoard/main/calendar-holidays/cn/v1/"
        let url = remote + "2027.json"
        func repository() -> HolidayRepository {
            .init(directory: directory, bundled: root, configuration: FixtureHTTP.configuration)
        }
        let same = repository()
        var revisions = [UInt32]()
        var shown = [Int: HolidayYear]()
        var clock = date(1)
        await same.refresh(2027, now: clock) { shown[2027] = $0; revisions.append($0.revision) }
        try c.require(revisions == [first.revision] && FixtureHTTP.calls(url).count == 1, "offline_bundle")
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var days = json["days"] as! [String: Any]
        days.removeValue(forKey: "2027-01-31")
        days["2027-01-04"] = ["name": "元旦", "type": "makeupWorkday"]
        days["2027-01-12"] = ["name": "春节", "type": "dayOff"]
        json["days"] = days
        json["revision"] = first.revision + 1
        let update = try JSONSerialization.data(withJSONObject: json)
        FixtureHTTP.serve(url, 200, update, headers: ["ETag": "\"fixture\""])
        await same.refresh(2027, now: clock.addingTimeInterval(60)) { shown[2027] = $0 }
        try c.require(FixtureHTTP.calls(url).count == 1 && info(31).display(using: shown).work == true, "holiday_ttl")
        clock.addTimeInterval(86500)
        await same.refresh(2027, now: clock) { shown[2027] = $0; revisions.append($0.revision) }
        try c.require(revisions == [first.revision, first.revision, first.revision + 1], "new_revision")
        try c.require(info(4).display(using: shown).work == true && info(12).display(using: shown).work == false &&
                      info(31).display(using: shown).work == nil, "annual_correction")
        for (status, body) in [(304, Data()), (404, Data()), (200, data), (200, Data("invalid".utf8)),
                               (200, Data(repeating: 97, count: 65537)), (0, Data())] {
            FixtureHTTP.serve(url, status, body)
            clock.addTimeInterval(86500)
            revisions.removeAll()
            await repository().refresh(2027, now: clock) { revisions.append($0.revision) }
            try c.require(revisions == [first.revision + 1], "holiday_cache")
            try c.require(FixtureHTTP.calls(url).last?.value(forHTTPHeaderField: "If-None-Match") == "\"fixture\"", "etag")
        }
        await same.refresh(2028, now: clock) { shown[2028] = $0 }
        try c.require(shown[2028] == nil && FixtureHTTP.calls(remote + "2028.json").count == 1 &&
                      info(4, 2028).display(using: shown).work == nil, "next_year")
        try c.require(CalendarTodoBadge.label(for: 0) == nil && CalendarTodoBadge.label(for: 100) == "99+", "badge")
    }

    private static func settings(_ c: Checks) async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let book = FixtureCalendar()
        var granted = true
        let calendar = AppleCalendarSyncService(store: book, defaults: defaults, hasAccess: { granted })
        let remote = FixtureReminders()
        let reminders = AppleRemindersSyncService(bridge: remote, defaults: defaults)
        let weather = CalendarWeather(defaults: defaults)
        let city = WeatherCity(name: "Fixture", region: nil, country: nil, latitude: 30, longitude: 120, zone: "Asia/Shanghai")
        var requests = ["other": UNNotificationRequest(identifier: "other", content: UNMutableNotificationContent(), trigger: nil)]
        var pending: (([UNNotificationRequest]) -> Void)?
        var notify = true
        defaults.set(true, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
        let notices = TodoReminderService(defaults: defaults, addRequest: { request, done in
            guard notify else { done(CocoaError(.userCancelled)); return }
            requests[request.identifier] = request
            done(nil)
        }, removeRequests: { ids in ids.forEach { requests.removeValue(forKey: $0) } },
           pendingRequests: { pending = $0 }, permissionCheck: { notify })
        try c.require(pending == nil, "no_startup_cleanup")
        let date = Date().addingTimeInterval(3600)
        let item = TodoItem(id: 41, text: "fixture", dueDate: date)
        var changes = 0
        reminders.startObserving { changes += 1 }
        for bits in 0..<16 {
            let events = bits & 1 != 0, sync = bits & 2 != 0, alerts = bits & 4 != 0, forecast = bits & 8 != 0
            defaults.set(events, forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
            defaults.set(sync, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
            defaults.set(alerts, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
            reminders.refreshObservation()
            calendar.startObserving()
            notices.cancelReminder(for: 41)
            notices.scheduleReminder(for: item)
            weather.select(forecast ? city : nil)
            var fetched = false
            await weather.refreshWhileVisible { _ in fetched = true; throw URLError(.notConnectedToInternet) }
            try c.require(calendar.isEnabled == events && reminders.isEnabled == sync && fetched == forecast &&
                          weather.failed == forecast && (requests["todo-41"] != nil) == alerts, "independent")
        }
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        calendar.stopObserving()
        reminders.stopObserving()
        notices.stop(keepScheduled: true)
        try c.require(pending == nil && requests["todo-41"] != nil, "keep_notifications")
        notices.start()
        notices.stop(keepScheduled: false)
        guard let stale = pending else { throw Failure("NO_PENDING") }
        notices.start()
        stale(Array(requests.values))
        try await Task.sleep(nanoseconds: 30_000_000)
        try c.require(requests["todo-41"] != nil, "stale_callback")
        notices.stop(keepScheduled: false)
        pending?(Array(requests.values))
        try await Task.sleep(nanoseconds: 500_000_000)
        notices.scheduleReminder(for: item)
        try c.require(Set(requests.keys) == ["other"], "no_notifications")
        try c.require(!reminders.isEnabled && !calendar.isEnabled && changes == 0, "reminder_stopped")
        notify = false
        notices.start()
        let allowed = await notices.hasPermission
        notices.scheduleReminder(for: item)
        try c.require(!allowed && Set(requests.keys) == ["other"], "notification_denied")
        notices.stop(keepScheduled: true)
        reminders.startObserving { changes += 1 }
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        try await Task.sleep(nanoseconds: 550_000_000)
        try c.require(changes == 1 && reminders.isEnabled && !calendar.isEnabled, "restart_reminders")
        reminders.stopObserving()
        calendar.startObserving()
        calendar.loadMonth(containing: date)
        let following = Calendar.current.date(byAdding: .day, value: 1, to: date)!
        guard let id = calendar.createAllDayEvent(title: "  Event ", date: date, reminderDate: date, recurrence: .weekly)
        else { throw Failure("NO_EVENT") }
        for _ in 0..<100 where calendar.events(on: date).isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        try c.require(calendar.events(on: date).map(\.title) == ["Event"] && calendar.events(on: following).isEmpty &&
                      calendar.events(on: date).first?.isAllDay == true && book.event(withIdentifier: id)?.alarms.count == 1, "all_day")
        try c.require(calendar.events(on: date).first?.isRecurring == true, "event_recurrence")
        granted = false
        calendar.reloadCurrentMonth()
        calendar.deleteEvent(identifier: id)
        try c.require(calendar.eventsByDay.isEmpty && book.event(withIdentifier: id) != nil &&
                      calendar.createAllDayEvent(title: "Denied", date: date) == nil, "calendar_denied")
        granted = true
        calendar.startObserving()
        calendar.deleteEvent(identifier: id, deleteSeries: true)
        try c.require(book.removedSpan == .futureEvents && book.event(withIdentifier: id) == nil, "event_series")
        calendar.stopObserving()
        try c.require(!calendar.isEnabled && calendar.eventsByDay.isEmpty, "event_stopped")
        weather.select(city)
        await weather.refreshWhileVisible { _ in weather.stop(); throw URLError(.cancelled) }
        try c.require(!weather.failed && weather.saved == [city], "weather_cancel")
        weather.select(city)
        let forecast = try JSONDecoder().decode(WeatherDay.self,
            from: Data(#"{"date":"2027-01-02","high":25,"low":13,"condition":"clear","hours":[]}"#.utf8))
        let day = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 2))!
        var fetches = 0
        for _ in 0..<2 {
            let task = Task { @MainActor in await weather.refreshWhileVisible { _ in fetches += 1; return [forecast] } }
            try await Task.sleep(nanoseconds: 60_000_000)
            task.cancel()
            await task.value
            try c.require(weather.day(day)?.high == 25 && fetches == 1, "weather_cache")
        }
        weather.select(nil)
        try c.require(CalendarWeather(defaults: defaults).selection == nil && weather.saved == [city], "weather_off")
        weather.remove(city)
        try c.require(weather.saved.isEmpty, "remove_city")
    }


    private static func todo(_ c: Checks) async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let host = FixtureHost()
        PluginHostBridge.context = host
        guard let group = PluginAppGroupStore.containerURL()?.resolvingSymlinksInPath(),
              group.path.hasPrefix(c.home.path + "/"),
              PluginAppGroupStore.suiteName == WidgetSnapshotStore.appGroupID,
              WidgetSnapshotStore.appGroupID.hasPrefix("dev.fixture.") else { throw Failure("GROUP") }
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        let repo = TodoRepository(databaseURL: c.home.appendingPathComponent("items.db"))
        let future = Date(timeIntervalSinceNow: 86400)
        let earlier = Date(timeIntervalSinceNow: -3600)
        let a = try await repo.insert(.init(text: "alpha fixture", priority: .medium, sortOrder: 1, dueDate: future))
        let b = try await repo.insert(.init(text: "beta", priority: .low, sortOrder: 0, dueDate: earlier))
        let active = try await repo.fetchActive(limit: nil)
        try c.require(active.compactMap(\.id) == [b, a], "todo_order")
        let hits = try await repo.search(query: "fixture")
        try c.require(hits.count == 1 && hits[0].id == a, "todo_search")
        let overdue = try await repo.fetchOverdue()
        try c.require(overdue.compactMap(\.id) == [b], "todo_overdue")
        try await repo.updatePriority(id: a, priority: .high)
        try await repo.updateDueDate(id: b, dueDate: nil)
        let updated = try await repo.fetchByID(a)
        let second = try await repo.fetchByID(b)
        try c.require(updated?.priority == .high && second?.dueDate == nil &&
                      abs((updated?.dueDate ?? .distantPast).timeIntervalSince(future)) < 1, "todo_edit")
        try await repo.markCompleted(id: b)
        let recent = try await repo.fetchRecentlyCompleted()
        try c.require(recent.count == 1 && recent.first?.id == b && recent.first?.completedAt != nil, "complete")
        try await repo.markUncompleted(id: b)
        let done = try await repo.totalCompleted()
        try c.require(done == 0, "undo_complete")
        try await repo.delete(id: b)
        let old = Date(timeIntervalSinceNow: -10 * 86400)
        _ = try await repo.insert(.init(text: "finished", isCompleted: true, completedAt: old, createdAt: old))
        let evicted = try await repo.deleteCompletedOlderThan(days: 5)
        let total = try await repo.totalCount()
        try c.require(evicted == 1 && total == 1, "retention")

        let device = FixtureReminders()
        defaults.set(true, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
        let sync = AppleRemindersSyncService(bridge: device, defaults: defaults)
        sync.setSyncedListIDs(["fixture"])
        sync.setDefaultListID(" fixture ")
        device.isAuthorized = false
        sync.startObserving {}
        let denied = await sync.sync(repository: repo)
        try c.require(!denied && !sync.isEnabled && device.count == 0, "reminder_denied")
        device.isAuthorized = true
        sync.refreshObservation()
        let linked = await sync.sync(repository: repo)
        guard let saved = try await repo.fetchByID(a), let token = saved.reminderIdentifier else { throw Failure("REMINDER") }
        try c.require(linked && device.count == 1 && saved.listIdentifier == "fixture" &&
                      saved.groupKey == "list:fixture" && saved.listColor != nil, "reminder_link")
        _ = await sync.sync(repository: repo)
        let linkedRows = try await repo.fetchAllLinkedToReminders()
        try c.require(device.count == 1 && linkedRows.count == 1 && linkedRows[0].reminderIdentifier == token, "sync_dedup")
        var remote = saved
        remote.text = "updated title"
        _ = await device.createOrUpdate(todo: remote)
        _ = await sync.sync(repository: repo)
        let mirror = try await repo.fetchByReminderIdentifier(token)
        try c.require(mirror?.text == "updated title" && mirror?.id == a, "sync_update")
        sync.stopObserving()
        await sync.pushDeleted(reminderIdentifier: token)
        try c.require(device.count == 1 && !sync.isEnabled, "disabled_sync")
        let countdown = WidgetCountdownItem(id: "fixture", title: "countdown", daysRemaining: 3, targetDateText: "2030-01-01")
        WidgetSnapshotStore.saveSchedule(.init(todayDateText: "today", lunarText: "Lunar", countdowns: [countdown],
                                                todos: [], pendingCount: 0, updatedAt: Date()))
        for expected in [1, 0] {
            if expected == 0 { try await repo.delete(id: a) }
            let list = try await repo.fetchActive(limit: nil)
            let before = host.reloads
            WidgetSnapshotPublisher.shared.publishSchedule(from: list, immediate: true)
            for _ in 0..<100 where host.reloads == before { try await Task.sleep(nanoseconds: 10_000_000) }
            guard let snapshot = WidgetSnapshotStore.loadSchedule() else { throw Failure("WIDGET") }
            try c.require(host.reloads == before + 1 && snapshot.todos.count == expected &&
                          snapshot.pendingCount == expected && snapshot.todos.first?.title == list.first?.text &&
                          snapshot.countdowns == [countdown] && snapshot.lunarText == "Lunar",
                          expected == 0 ? "widget_empty" : "widget_update")
        }
    }
}

