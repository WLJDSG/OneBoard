# NetworkCapture · Views

抓包工作台的原生列表、详情检查器、JSON 阅读与交互动效；不直接读写数据库或引擎。

- [CaptureWorkbenchView.swift](CaptureWorkbenchView.swift) — 工作台主界面：主布局骨架、顶部栏、侧边栏以及 `CaptureWindowManager` 窗口管理。
- [CaptureWorkbenchView+Traffic.swift](CaptureWorkbenchView+Traffic.swift) — 工作台核心区：抓包流列表、引导页、详情检查、AI 助手与引擎状态区。
- [CaptureWorkbenchView+Sheets.swift](CaptureWorkbenchView+Sheets.swift) — 工作台操作面板与工具动作：证书安装、重放、规则/断点、历史会话、对比、本地 Mock 与导入导出。
- [CaptureRequestTable.swift](CaptureRequestTable.swift) — AppKit 单元格绘制的请求表，支持多选、排序、右键菜单和离屏辅助功能读取。
- [CaptureMessageInspectorView.swift](CaptureMessageInspectorView.swift) — 持久的请求/响应检查器，切换正文、Header、查询参数和文本/JSON/十六进制视图。
- [CaptureInspectorView.swift](CaptureInspectorView.swift) — 状态标签、Header 网格、请求概览和两条请求的差异对比视图。
- [CaptureBodyView.swift](CaptureBodyView.swift) — 按内容类型准备文本、可折叠 JSON、图片或十六进制正文预览。
- [CaptureJSONView.swift](CaptureJSONView.swift) — 原生表格复用的 JSON 折叠阅读器，支持行号、展开/折叠与放大。
- [CaptureInteractionDesign.swift](CaptureInteractionDesign.swift) — 工作台动效常量与结果显现修饰器，跟随系统“减少动态效果”降级。

[返回 NetworkCapture](../README.md) · [工程结构](../../README.md)
