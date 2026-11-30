# Screenshot · Services

执行屏幕与窗口捕获、标注渲染、长截图拼接、OCR、翻译和历史存取；不承载界面状态。

- [ScreenshotCaptureService.swift](ScreenshotCaptureService.swift) — 逐显示器截图后建立全屏遮罩，完成区域框选、窗口轮廓与指针路由，返回 `ScreenshotResult`。
- [ScreenshotWindowOutline.swift](ScreenshotWindowOutline.swift) — 独立捕获窗口 alpha 并提取外轮廓，过滤阴影光晕、收紧选区。
- [ScreenshotColorSampler.swift](ScreenshotColorSampler.swift) — 把截图规范化为 sRGB，放大取色并输出 RGB/Hex，管理取色面板生命周期。
- [AnnotationService.swift](AnnotationService.swift) — 标注图层集合、选中工具/颜色、撤销重做、批量改样式及导出渲染。
- [MosaicPixels.swift](MosaicPixels.swift) — 按原图坐标生成对齐的固定方格马赛克，预览与导出共用。
- [LongScreenshotCaptureService.swift](LongScreenshotCaptureService.swift) — 手动长截图：滚动帧捕获、重叠比对与拼接、选区布局、撤销/完成/取消。
- [OCRService.swift](OCRService.swift) — OCR 协议、Apple Vision 实现、第三方视觉接口与按配置创建服务的工厂。
- [TranslationService.swift](TranslationService.swift) — Apple Translation、Google、DeepL 翻译实现、错误类型与服务工厂。
- [ConfiguredAITranslationService.swift](ConfiguredAITranslationService.swift) — 复用 AIModels 的供应商连接和本机凭据调用翻译，不切换 Codex/Claude 活动配置。
- [ScreenshotHistoryStore.swift](ScreenshotHistoryStore.swift) — 文件式历史记录（`meta.json`、原图/缩略图/视频），负责保存、删除、保留上限、导出与跨进程刷新。

[返回 Screenshot](../README.md) · [工程结构](../../README.md)
