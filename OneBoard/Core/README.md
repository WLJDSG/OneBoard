# Core · 基础设施

提供数据库、凭据存储、主题、本地化及基础工具。

## 阅读入口

- [Database/DatabaseManager.swift](Database/DatabaseManager.swift)
- [Theme/SettingsDesign.swift](Theme/SettingsDesign.swift)
- [OneBoardCoreExports.swift](OneBoardCoreExports.swift) — 导出独立 SwiftPM 基础 target `OneBoardCore`

## 归属边界

Database 管理持久化和迁移；Theme 管理公共视觉；Localization、Utilities 和 Extensions 编译为独立底层 target `OneBoardCore`，由 `OneBoardKit` 依赖并自动再导出。具体功能流程留在 Modules。

[返回工程结构](../README.md)
