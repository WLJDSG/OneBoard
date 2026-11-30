# Screenshot · Views

截图遮罩、标注画布与工具栏、贴图、OCR/翻译浮窗和截屏历史条；负责原生窗口生命周期与交互呈现。

- [ScreenshotOverlayView.swift](ScreenshotOverlayView.swift) — 全屏遮罩内容：裁剪映射、框选/移动/调整、放大镜联动、内联工具栏宿主与事件管理器。
- [ScreenshotMagnifier.swift](ScreenshotMagnifier.swift) — 在遮罩内部绘制放大镜和坐标/色值提示，不另开抢鼠标事件的窗口。
- [AnnotationCanvasView.swift](AnnotationCanvasView.swift) — 截图底图与标注层渲染，支持图层选择、拖动、缩放、文字编辑和马赛克预览。
- [AnnotationToolbarView.swift](AnnotationToolbarView.swift) — 独立悬浮标注工具栏：工具与快捷色、样式参数、完成/保存/贴图/OCR/翻译/长截图入口，并管理结果浮窗。
- [AnnotationIcon.swift](AnnotationIcon.swift) — 工具栏与操作按钮使用的分层矢量图标。
- [PinnedScreenshotWindow.swift](PinnedScreenshotWindow.swift) — 置顶贴图的缩放视图，双击关闭。
- [LiveTextOCRWindow.swift](LiveTextOCRWindow.swift) — 在原图上启用 Live Text 实景选字的浮窗管理器。
- [OCRBubbleWindowManager.swift](OCRBubbleWindowManager.swift) — OCR 结果气泡面板、布局与复制交互。
- [ScreenshotHistoryTimelineView.swift](ScreenshotHistoryTimelineView.swift) — 底部历史条、滚动/关闭监听，以及录像预览窗口 `RecordingPreviewWindowManager`。
- [TranslationPanelView.swift](TranslationPanelView.swift) — 翻译面板界面：语言选择、源/译文编辑、服务与供应商切换。
- [TranslationPanelWindowManager.swift](TranslationPanelWindowManager.swift) — 翻译浮窗的创建、定位、拖动手柄与关闭。
- [TranslationSettingsView.swift](TranslationSettingsView.swift) — 翻译源/目标语言、OCR 语言与翻译服务预设设置。

[返回 Screenshot](../README.md) · [工程结构](../../README.md)
