import Foundation

/// 日期格与侧栏共用同一截止日分组；不把创建日期当作计划日期。
struct CalendarTodoSnapshot {
    private let calendar: Calendar
    private let scheduled: [Date: [TodoItem]]
    let unscheduled: [TodoItem]

    init(items: [TodoItem], calendar: Calendar = .current) {
        self.calendar = calendar
        var scheduled: [Date: [TodoItem]] = [:]
        var unscheduled: [TodoItem] = []
        for item in items where !item.isCompleted {
            if let date = item.dueDate {
                scheduled[calendar.startOfDay(for: date), default: []].append(item)
            } else {
                unscheduled.append(item)
            }
        }
        self.scheduled = scheduled
        self.unscheduled = unscheduled
    }

    func items(on date: Date) -> [TodoItem] {
        scheduled[calendar.startOfDay(for: date)] ?? []
    }
}
