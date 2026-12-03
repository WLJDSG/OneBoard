# Tests · Todo

待办模块回归：Apple 提醒事项双向同步、本地历史日期分组与截止提醒调度。

## 文件
- [AppleRemindersSyncTests.swift](AppleRemindersSyncTests.swift) — 优先级映射往返、推送新增/更新/删除、双向拉取完成与删除、提醒列表元数据与筛选、默认列表回写。
- [TodoHistoryDateTests.swift](TodoHistoryDateTests.swift) — 上海午夜按本地日分组、负时区不把深夜算到次日、30 天首日含明日不含、DST 重复小时与日历边界、非正区间为空。
- [TodoReminderTests.swift](TodoReminderTests.swift) — 完成/删除/清除截止取消提醒、改期替换同一提醒并保留秒、禁用通知不提交、只取消待办请求、权限拒绝延迟恢复、迟到禁用不提交、过期不触发、失败保留旧提醒。
- [WidgetScheduleSnapshotTests.swift](WidgetScheduleSnapshotTests.swift) — 桌面日程与待办小组件快照 `displaySignature` 变更判定测试。

[返回 Tests](../../README.md)
