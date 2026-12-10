# Screenshot · Models

截图、标注与翻译共用的值类型：工具枚举、选区几何、窗口候选和语言/服务选项。

- [AnnotationLayer.swift](AnnotationLayer.swift) — 标注工具枚举与图层模型，覆盖矩形、椭圆、箭头、文字、马赛克、序号，并提供可持久化版本和 `ScreenshotResult`。
- [CalloutGeometry.swift](CalloutGeometry.swift) — 智能文字引线框在目标附近、画布边界内的定位计算。
- [ScreenshotSelection.swift](ScreenshotSelection.swift) — 八向缩放手柄、选区阶段与拖动路由、几何换算，以及内联工具栏的摆放位置。
- [ScreenshotSelectionStateMachine.swift](ScreenshotSelectionStateMachine.swift) — 截图选区与标注流程纯函数状态机，便于无 UI 单元测试。
- [ScreenshotWindowCandidate.swift](ScreenshotWindowCandidate.swift) — 遮罩出现前快照可见窗口顺序，只保留窗口 ID 与几何信息，用于窗口吸附。
- [TranslationLanguage.swift](TranslationLanguage.swift) — 翻译面板的源/目标语言选项与显示名。
- [TranslationServiceType.swift](TranslationServiceType.swift) — Apple、Google、DeepSeek 翻译服务枚举及持久化选择；旧 DeepL 值回退 Apple。

[返回 Screenshot](../README.md) · [工程结构](../../README.md)
