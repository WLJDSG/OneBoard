# Tests · Screenshot
截图模块回归：选区/窗口捕获、标注渲染与撤销、长截图拼接、放大镜、历史、OCR/翻译及会话生命周期。
## 文件
- [AnnotationServiceTests.swift](AnnotationServiceTests.swift) — Retina 长图/缩略图/导出保持像素与单像素条纹，蒙版坐标映射、图层撤销重做、编号/颜色/尺寸与 callout 居中。
- [AnnotationViewModelTests.swift](AnnotationViewModelTests.swift) — 双击复用行内编辑、尺寸标签、翻转坐标与鼠标方向、数字键选工具、重做恢复。
- [GoogleTranslationServiceTests.swift](GoogleTranslationServiceTests.swift) — 限流 HTML 返回可操作错误且不泄露响应体。
- [LongScreenshotOverlayRegressionTests.swift](LongScreenshotOverlayRegressionTests.swift) — 固定页脚、快速滚动、噪声、暗色稀疏屏与 Retina 文本滚动的匹配及无缝追加。
- [MosaicPixelsTests.swift](MosaicPixelsTests.swift) — 调整马赛克区域时重叠方块保持稳定。
- [PinnedScreenshotWindowTests.swift](PinnedScreenshotWindowTests.swift) — 置顶贴图滚轮/捏合中心等比缩放与最小/最大边界夹取。
- [ScreenshotExperienceRegressionTests.swift](ScreenshotExperienceRegressionTests.swift) — 旧字号夹取、静止重复行不追加、sRGB/Retina 采样、callout 撤销、弹窗前后序、菜单栏/程序坞排除、多屏采集与失败槽位。
- [ScreenshotHistoryTests.swift](ScreenshotHistoryTests.swift) — 标注层 Codable 往返、历史保存/重载/更新/裁剪/删除、清除撤销与样式批量应用、Gemini 双额度分组。
- [ScreenshotMagnifierTests.swift](ScreenshotMagnifierTests.swift) — 放大镜跟随拖动并在松开消失、跨屏不等待旧 exit、渲染原像素与可读面板、Retina 中心与屏幕边缘。
- [ScreenshotOverlayCropTests.swift](ScreenshotOverlayCropTests.swift) — 右外接屏独立采集项、顶部选区坐标、CGImage 裁切翻转/边界钳制、紧凑选区不双重裁切。
- [ScreenshotSelectionTests.swift](ScreenshotSelectionTests.swift) — 透明窗口回退、迟到描边与吸附取消；工具栏/全屏/程序坞定位；移动、八向缩放、最小尺寸与锁定；窗口预览与跨屏坐标。
- [ScreenshotSessionLifecycleTests.swift](ScreenshotSessionLifecycleTests.swift) — Retina 逻辑尺寸、长图宽高比、OCR 小屏与浮窗尺寸、会话关闭幂等、标注/文字/输出/翻译/OCR 路由与清理。
- [SelectedTextCaptureTests.swift](SelectedTextCaptureTests.swift) — 延迟复制捕获选区并恢复原剪贴板。
- [SelectedTextTranslationTests.swift](SelectedTextTranslationTests.swift) — 缺权限先请求授权、空选区不操作、选区即时翻译。
- [TranslationPanelViewModelTests.swift](TranslationPanelViewModelTests.swift) — 语言限制与推断、临时改动不落库、重译/切服务/清空、未配置 AI 与缺 Key 错误、交换语言、过期结果与复制。
[返回 Tests](../../README.md)
