# Modules/TodoCalendar

本地待办、农历与日历订阅模块（`lazy` 级，严格剔除 Apple 提醒事项/日历/iCloud 同步）。

## 文件

- `TodoCalendarService.cs`：基于统一 SQLite 存储待办事项，提供农历日期换算、倒数日计算与 ICS 订阅解析。
