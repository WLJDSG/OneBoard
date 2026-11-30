# Calendar · Services

通过 EventKit 读取 macOS 系统日历，是模块唯一的外部数据同步层。

## 文件

[AppleCalendarSyncService.swift](AppleCalendarSyncService.swift) 定义面板使用的 `AppleCalendarEventItem`，按月加载事件与生日、监听日历库变更并做防抖刷新，同时向日历面板提供按日分组结果。

[返回 Calendar](../README.md) · [工程结构](../../../README.md)
