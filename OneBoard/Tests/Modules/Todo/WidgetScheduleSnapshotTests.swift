import Foundation
import XCTest
@testable import OneBoardKit

final class WidgetScheduleSnapshotTests: XCTestCase {
    func testScheduleSnapshotSignatureChangesOnCompletionToggle() {
        let base = WidgetScheduleSnapshot(
            todayDateText: "12月3日 周四",
            lunarText: "农历冬月十三",
            countdowns: [WidgetCountdownItem(id: "c1", title: "发版", daysRemaining: 5, targetDateText: "12/08")],
            todos: [WidgetTodoItem(id: "t1", title: "写测试", dueLabel: "今天", isOverdue: false, isCompleted: false)],
            pendingCount: 1,
            updatedAt: Date()
        )
        let toggled = WidgetScheduleSnapshot(
            todayDateText: "12月3日 周四",
            lunarText: "农历冬月十三",
            countdowns: base.countdowns,
            todos: [WidgetTodoItem(id: "t1", title: "写测试", dueLabel: "今天", isOverdue: false, isCompleted: true)],
            pendingCount: 0,
            updatedAt: Date().addingTimeInterval(60)
        )
        XCTAssertNotEqual(base.displaySignature, toggled.displaySignature)
    }
}
