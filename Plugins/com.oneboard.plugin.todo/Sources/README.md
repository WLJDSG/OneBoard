# Sources

待办插件源码：

- `TodoPluginEntry.swift` — 原生插件入口、设置插槽与跨插件动作（含 `queryRange`、`summary`、`addTodo`、`toggleCompleteByID`）。
- [TodoAutomation.swift](TodoAutomation.swift) — 受授权记录的读写、版本冲突、幂等回执与提交检查。
- `TodoPluginSupport.swift` — 本地化、常量、权限垫片、Widget 日程快照与待办设置视图。
- `TodoItem.swift`、`TodoRepository.swift`、`TodoServiceProvider.swift`、`TodoReminderService.swift`、`AppleRemindersSyncService.swift`、`TodoListViewModel.swift`、`TodoHistoryViewModel.swift`、`TodoSlidePanelView.swift`、`TodoRowView.swift`、`TodoDueDateEditor.swift`、`TodoHistoryView.swift`、`TodoSlidePanelWindowManager.swift` — 待办业务模型、SQLite 仓储、服务与界面。

[返回插件目录](../README.md)