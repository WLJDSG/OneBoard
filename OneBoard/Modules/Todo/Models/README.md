# Todo · Models

定义待办条目、优先级与系统提醒事项同步字段，并提供 GRDB 映射和界面计算属性。

- [TodoItem.swift](TodoItem.swift) — `Priority` 与 `TodoItem`：完成态、自定义排序、来源应用、截止时间、提醒标识及列表归属；`isOverdue`、`groupKey`、`listColor` 等属性供列表与日历共用，`FetchableRecord`/`PersistableRecord` 映射 `todos` 表。

模型只声明数据结构，持久化、提醒调度和同步逻辑分别由 Services 承担。

[返回 Todo](../README.md) · [工程结构](../../../README.md)
