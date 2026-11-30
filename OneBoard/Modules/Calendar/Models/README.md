# Calendar · Models

定义月历网格与按截止日聚合待办的纯数据结构，不持有窗口、存储或事件订阅。

## 文件

[CalendarGrid.swift](CalendarGrid.swift) 提供周起始配置、42 格月视图日期与星期标题；[CalendarTodoSnapshot.swift](CalendarTodoSnapshot.swift) 将未完成待办按截止日分组，并单独保留未排期项，供日期格与侧栏共用；[CalendarRecurrence.swift](CalendarRecurrence.swift) 定义日程的不重复/每天/每周/每月/每年选项。

[返回 Calendar](../README.md) · [工程结构](../../../README.md)
