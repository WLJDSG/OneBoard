import AppKit
import Foundation

private final class WidgetHost: NSObject, OneBoardPluginHostContext {
  @MainActor var reloads = 0
  @MainActor func reloadWidgets() { reloads += 1 }
  func localize(_ key: String) -> String { key }
  func hasFullDiskAccess() -> Bool { false }
  func hasAccessibilityPermission() -> Bool { false }
  func hasScreenRecordingPermission() -> Bool { false }
  func log(level: String, message: String) {}
  func pluginDataDirectory(for pluginID: String) -> String { NSHomeDirectory() }
  func openFullDiskAccessSettings() { preconditionFailure() }
  func promptAccessibilityPermission() { preconditionFailure() }
  func openScreenRecordingSettings() { preconditionFailure() }
  func readClipboardString() -> String { preconditionFailure() }
  func writeClipboardString(_ text: String) { preconditionFailure() }
}

@main
private enum TodoWidgetCheck {
  @MainActor static func main() async throws {
    let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
    precondition(home.lastPathComponent.hasPrefix("todo-widget-"))
    precondition(PluginAppGroupStore.suiteName == WidgetSnapshotStore.appGroupID)
    precondition(PluginAppGroupStore.suiteName.hasPrefix("dev.fixture."))
    let folder = PluginAppGroupStore.containerURL()!.resolvingSymlinksInPath()
    precondition(folder.path.hasPrefix(home.path + "/"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let host = WidgetHost()
    PluginHostBridge.context = host
    let repository = TodoRepository(databaseURL: home.appendingPathComponent("fixture.db"))
    let countdown = WidgetCountdownItem(
      id: "date", title: "纪念日", daysRemaining: 2, targetDateText: "2030-01-01")
    WidgetSnapshotStore.saveSchedule(
      .init(
        todayDateText: "今天", lunarText: "初一", countdowns: [countdown],
        todos: [], pendingCount: 0, updatedAt: Date()))
    let id = try await repository.insert(TodoItem(text: "隔离样例"))
    for number in [1, 0] {
      if number == 0 { try await repository.delete(id: id) }
      let items = try await repository.fetchActive(limit: nil)
      let before = host.reloads
      WidgetSnapshotPublisher.shared.publishSchedule(from: items, immediate: true)
      for _ in 0..<100 where host.reloads == before { try await Task.sleep(for: .milliseconds(10)) }
      precondition(host.reloads == before + 1)
      guard let snapshot = WidgetSnapshotStore.loadSchedule() else {
        let data = try Data(
          contentsOf: folder.appendingPathComponent(WidgetSnapshotStore.scheduleFileName))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        _ = try decoder.decode(WidgetScheduleSnapshot.self, from: data)
        preconditionFailure("No snapshot returned by widget reader")
      }
      precondition(snapshot.pendingCount == number && snapshot.todos.count == number)
      precondition(snapshot.todos.first?.title == items.first?.text)
      precondition(snapshot.countdowns == [countdown] && snapshot.lunarText == "初一")
    }
    print(
      "PASS: 1 → 0 tasks, two reload callbacks, widget reader retained countdown and lunar date")
  }
}
