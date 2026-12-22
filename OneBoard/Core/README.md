# Core · 基础设施

提供数据库、凭据存储、主题、本地化、插件机制及基础工具。

## 阅读入口

- [Automation/README.md](Automation/README.md) — 授权会话、签名插件动作、提交前撤销与请求调度。
- [Database/DatabaseManager.swift](Database/DatabaseManager.swift)
- [Theme/SettingsDesign.swift](Theme/SettingsDesign.swift)
- [Plugins/README.md](Plugins/README.md) — 微内核插件契约、注册表、验签与双轨运行时
- [NativeBridge/README.md](NativeBridge/README.md) — macOS 动态桥接 `CoreRust`（`liboneboard_ffi.dylib`）
- [Resources/README.md](Resources/README.md) — 跨平台统一资源管理器（CPU/内存/有界队列/子进程/256KB缓存/低电量）
- [OneBoardCoreExports.swift](OneBoardCoreExports.swift) — 导出独立 SwiftPM 基础 target `OneBoardCore`

## 归属边界

Database 管理持久化和迁移；Theme 管理公共视觉；Localization、Utilities、Extensions 与 Plugins 编译为独立底层 target `OneBoardCore`，由 `OneBoardKit` 依赖并自动再导出。具体功能流程留在 Modules。

[返回工程结构](../README.md)
