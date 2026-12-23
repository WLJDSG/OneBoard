import AppKit
import SwiftUI

@MainActor
final class CalendarPanelWindowManager {
    static let shared = CalendarPanelWindowManager()
    let card = HoverCardController(title: "日程", size: CGSize(width: 960, height: 590)) { AnyView(CalendarPanelView()) }
    init() {
        card.willOpen = { TodoListViewModel.shared.refreshFromTodoPlugin() }
    }
    func show() { card.show() }
    func toggle() { card.toggle() }
    func attach(to view: NSView) { card.attach(to: view) }
    func setPinned(_ pinned: Bool) { card.setPinned(pinned) }
}
