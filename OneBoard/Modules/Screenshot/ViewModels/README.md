# Screenshot · ViewModels

截图会话的界面状态与操作协调：启动捕获、标注面板布局、鼠标交互，以及独立翻译窗口的请求生命周期。

- [ScreenshotViewModel.swift](ScreenshotViewModel.swift) — 串联截图、标注面板与结果处理（复制、保存、历史再编辑），计算标注画布的显示尺寸和原点。
- [AnnotationViewModel.swift](AnnotationViewModel.swift) — 标注工具的鼠标/键盘交互、选区与图层拖动缩放、文字和序号编辑、坐标映射及撤销重做转发。
- [TranslationPanelViewModel.swift](TranslationPanelViewModel.swift) — 管理翻译源文本、语言、服务/供应商选择，取消过期请求并驱动 Apple Translation 会话。

[返回 Screenshot](../README.md) · [工程结构](../../README.md)
