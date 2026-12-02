# App · 应用装配

应用生命周期、全局设置及设置窗口装配。

## 阅读入口

- [AppDelegate.swift](AppDelegate.swift)
- [OneBoardApp.swift](OneBoardApp.swift)
- [SingleInstanceLock.swift](SingleInstanceLock.swift) — 主进程 `flock` 单实例独占锁
- [HistorySettingsView.swift](HistorySettingsView.swift) — 剪贴板与截图/录屏历史的统一保留策略设置页
- [ScheduleSettingsView.swift](ScheduleSettingsView.swift) — 日历与待办合并后的统一设置页

## 归属边界

只负责组装功能模块和启动/退出协调，业务实现留在 Modules。

[返回工程结构](../README.md)
