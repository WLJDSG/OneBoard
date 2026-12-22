import AppKit
import EventKit
import UserNotifications

// The fixture compiles the two EventKit adapters against the same isolated defaults.
extension Constants.UserDefaultsKeys {
    static let calendarSyncWithAppleCalendar = "calendar_sync_with_apple_calendar"
}

private struct ReminderBridge: AppleRemindersBridge {
    var isAuthorized: Bool { true }
    func availableLists() -> [AppleReminderListInfo] { [] }
    func createOrUpdate(todo: TodoItem) async -> AppleReminderRecord? { nil }
    func delete(identifier: String) async {}
    func fetchAllIncomplete(listIdentifiers: Set<String>?) async -> [AppleReminderRecord] { [] }
    func fetchReminder(identifier: String) async -> AppleReminderRecord? { nil }
}

@main
struct ScheduleServices {
    @MainActor static func main() async throws {
        let suite = "schedule.services." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let calendar = AppleCalendarSyncService(defaults: defaults, hasAccess: { true })
        let reminders = AppleRemindersSyncService(bridge: ReminderBridge(), defaults: defaults)
        let weather = CalendarWeather(defaults: defaults)
        let city = WeatherCity(name: "Fixture", region: nil, country: nil, latitude: 30, longitude: 120, zone: "Asia/Shanghai")
        var requests = [String: UNNotificationRequest]()
        let other = UNNotificationRequest(identifier: "other", content: UNMutableNotificationContent(), trigger: nil)
        requests["other"] = other
        var delayed: (([UNNotificationRequest]) -> Void)?
        let service = TodoReminderService(defaults: defaults, addRequest: { request, done in
            requests[request.identifier] = request
            done(nil)
        }, removeRequests: { ids in ids.forEach { requests.removeValue(forKey: $0) } },
           pendingRequests: { delayed = $0 }, permissionCheck: { true })
        let item = TodoItem(id: 41, text: "fixture", dueDate: Date().addingTimeInterval(3600))
        var changes = 0
        reminders.startObserving { changes += 1 }
        calendar.startObserving()
        precondition(!calendar.isEnabled && !reminders.isEnabled)
        for events in [false, true] {
            for sync in [false, true] {
                for alerts in [false, true] {
                    for forecast in [false, true] {
                        defaults.set(events, forKey: Constants.UserDefaultsKeys.calendarSyncWithAppleCalendar)
                        defaults.set(sync, forKey: Constants.UserDefaultsKeys.todoSyncWithAppleReminders)
                        defaults.set(alerts, forKey: Constants.UserDefaultsKeys.todoShowNotifications)
                        reminders.refreshObservation()
                        calendar.startObserving()
                        service.cancelReminder(for: 41)
                        service.scheduleReminder(for: item)
                        weather.select(forecast ? city : nil)
                        var fetched = false
                        await weather.refreshWhileVisible { _ in
                            fetched = true
                            throw URLError(.notConnectedToInternet)
                        }
                        precondition(fetched == forecast && weather.failed == forecast)
                        precondition(calendar.isEnabled == events && reminders.isEnabled == sync)
                        precondition((requests["todo-41"] != nil) == alerts)
                    }
                }
            }
        }
        // An already dispatched EventKit notification must not re-enter after disable.
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        calendar.stopObserving()
        reminders.stopObserving()
        service.stop(keepScheduled: true)
        precondition(delayed == nil && requests["todo-41"] != nil)
        service.start()
        service.stop(keepScheduled: false)
        precondition(delayed != nil)
        let old = delayed
        service.start()
        old?(Array(requests.values))
        try await Task.sleep(for: .milliseconds(30))
        precondition(requests["todo-41"] != nil)
        service.stop(keepScheduled: false)
        delayed?(Array(requests.values))
        try await Task.sleep(for: .milliseconds(480))
        service.scheduleReminder(for: item)
        precondition(changes == 0 && Set(requests.keys) == ["other"])
        precondition(!calendar.isEnabled && !reminders.isEnabled)
        reminders.startObserving { changes += 1 }
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        try await Task.sleep(for: .milliseconds(550))
        precondition(changes == 1 && !calendar.isEnabled)
        reminders.stopObserving()
        calendar.startObserving()
        precondition(calendar.isEnabled && !reminders.isEnabled)
        calendar.stopObserving()
        weather.select(city)
        await weather.refreshWhileVisible { _ in
            weather.stop()
            throw URLError(.cancelled)
        }
        precondition(!weather.failed && weather.saved == [city])
        weather.select(nil)
        precondition(CalendarWeather(defaults: defaults).selection == nil && weather.saved == [city])
        print("16 independent settings, stale notifications, EventKit stop/restart and weather cancellation passed")
    }
}
