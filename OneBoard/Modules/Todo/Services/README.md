# Todo · Services

负责待办持久化、截止提醒、系统提醒事项同步和“服务”菜单入口。

- [TodoRepository.swift](TodoRepository.swift) — GRDB 读写：增删改查、FTS 搜索、排序、完成统计、过期查询与保留策略。
- [TodoReminderService.swift](TodoReminderService.swift) — 基于 UNUserNotificationCenter 登记或取消截止提醒，跟随通知开关与权限。
- [AppleRemindersSyncService.swift](AppleRemindersSyncService.swift) — 通过 EventKit 双向同步提醒事项列表，并观察外部变更。
- [TodoServiceProvider.swift](TodoServiceProvider.swift) — 把选中文本加入待办的 macOS Services 菜单入口。

[返回 Todo](../README.md) · [工程结构](../../../README.md)
