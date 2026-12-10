# Screenshot · Views

截图遮罩、标注画布与工具栏、贴图、OCR/翻译浮窗和截屏历史条；负责原生窗口生命周期与交互呈现。

- [ScreenshotOverlayView.swift](ScreenshotOverlayView.swift) — 全屏遮罩内容：裁剪映射、事件管理器、窗口候选与外框吸附。
- [ScreenshotOverlayContentView+Interaction.swift](ScreenshotOverlayContentView+Interaction.swift) — 遮罩鼠标/键盘交互、放大镜取色、内联标注触发与完成输出。
- [ScreenshotOverlayContentView+ToolbarAndDrawing.swift](ScreenshotOverlayContentView+ToolbarAndDrawing.swift) — 悬浮标注工具栏定位与拖拽、长截图入口、缩放手柄与尺寸提示绘制。
- [ScreenshotMagnifier.swift](ScreenshotMagnifier.swift) — 在遮罩内部绘制放大镜和坐标/色值提示，不另开抢鼠标事件的窗口。
- [AnnotationCanvasView.swift](AnnotationCanvasView.swift) — 截图底图与标注层渲染，支持图层选择、拖动、缩放、文字编辑和马赛克预览。
- [AnnotationToolbarView.swift](AnnotationToolbarView.swift) — 独立悬浮标注工具栏：工具与快捷色、样式参数、完成/保存/贴图/OCR/翻译/长截图入口，并管理结果浮窗。
- [AnnotationIcon.swift](AnnotationIcon.swift) — 工具栏与操作按钮使用的分层矢量图标。
- [PinnedScreenshotWindow.swift](PinnedScreenshotWindow.swift) — 置顶贴图的缩放视图，双击关闭。
- [LiveTextOCRWindow.swift](LiveTextOCRWindow.swift) — 在原图上启用 Live Text 实景选字的浮窗管理器。
- [OCRBubbleWindowManager.swift](OCRBubbleWindowManager.swift) — OCR 结果气泡面板、布局与复制交互。
- [ScreenshotHistoryTimelineView.swift](ScreenshotHistoryTimelineView.swift) — 底部截屏历史条窗口管理、筛选胶囊与节点卡片（复用 `OneBoardDesignSystem` 横向滚轮支持）。
- [RecordingPreviewPopupView.swift](RecordingPreviewPopupView.swift) — 录像预览弹窗、`AVPlayer` 裁剪回放与 GIF 导出面板。
- [TranslationPanelView.swift](TranslationPanelView.swift) — 翻译面板界面：语言选择、源/译文编辑、服务与供应商切换。
- [TranslationPanelWindowManager.swift](TranslationPanelWindowManager.swift) — 翻译浮窗的创建、定位、拖动手柄与关闭。
- [TranslationSettingsView.swift](TranslationSettingsView.swift) — 翻译源/目标语言、OCR 语言与翻译服务预设设置。

[返回 Screenshot](../README.md) · [工程结构](../../README.md)
