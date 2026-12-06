# LocalIntelligence · Views

提供「设置 → 本地知识库」页面，用于管理回想开关、本地模型状态、文件与 NAS 索引范围及隐私黑名单。

## 文件

- [LocalIntelligenceSettingsView.swift](LocalIntelligenceSettingsView.swift) — 硬件状态展示、引擎模式切换、云端预脱敏与日限流、空闲调度队列状态与屏幕时光机入口。
- [LocalPickerSheets.swift](LocalPickerSheets.swift) — 原生 SwiftUI 应用黑名单选择器与异步目录浏览器，替代 `NSOpenPanel` 避免主线程卡死。

[返回 LocalIntelligence](../README.md)
