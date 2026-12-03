# Tests · Clipboard

剪贴板模块回归：粘贴生命周期、预览缩略图与搜索查询。

## 文件
- [ClipboardPasteCoordinatorTests.swift](ClipboardPasteCoordinatorTests.swift) — 粘贴在监听忽略范围内执行，避免把粘贴结果回写为历史。
- [ClipboardPasteLifetimeTests.swift](ClipboardPasteLifetimeTests.swift) — 关闭浮窗后模型保留，直至延迟粘贴完成。
- [ClipboardPreviewTests.swift](ClipboardPreviewTests.swift) — 文件预览可反复替换为文本、大图有界缓存缩略图、长文本工作量有界、Unicode 保留与换行替换。
- [ClipboardSearchQueryTests.swift](ClipboardSearchQueryTests.swift) — 中文按子串匹配；空格分词要求每个词都命中。
- [TopAcrylicClipboardPerformanceTests.swift](TopAcrylicClipboardPerformanceTests.swift) — 顶部剪贴板元数据缓存截断、鼠标/键盘选中滚屏分离、横向滚轮平滑数学及速览窗口自适应尺寸。

[返回 Tests](../../README.md)
