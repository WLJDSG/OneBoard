# Core · Database 迁移

按版本号追加数据库结构变更，由 DatabaseManager 启动时顺序执行。

- [V1_CreateClipboardTable.swift](V1_CreateClipboardTable.swift) — 剪贴板历史表、时间/置顶索引与 FTS5 虚拟表
- [V2_CreateFileStageTable.swift](V2_CreateFileStageTable.swift) — 文件暂存表及书签、缩略图列
- [V3_CreateTodoTable.swift](V3_CreateTodoTable.swift) — 待办表、索引与 FTS5 全文搜索
- [V4_AddTodoSortOrder.swift](V4_AddTodoSortOrder.swift) — 待办 `sortOrder` 列与排序索引
- [V5_CreatePrivateDataTables.swift](V5_CreatePrivateDataTables.swift) — `private_records` 与 `application_state`
- [V10_AddTodoReminderIdentifier.swift](V10_AddTodoReminderIdentifier.swift) — 待办关联提醒事项的唯一标识
- [V11_AddTodoListMetadata.swift](V11_AddTodoListMetadata.swift) — 提醒事项列表标识、名称与颜色

追加约定：只新增下一个编号文件并在 `DatabaseManager` 注册，不改已发布迁移的 identifier 或 SQL；V6–V9 由 AIUsageStore、ClipboardTemplateStore、CryptoKeyStore、CaptureRepository 各自提供。

[返回 Database](../README.md) · [工程结构](../../../README.md)
