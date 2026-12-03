# Clipboard · Services

承担剪贴板轮询入库、历史与模板持久化、搜索及缩略图解码，隔离 I/O 和 UI 绘制。

## 文件

[ClipboardRepository.swift](ClipboardRepository.swift) 负责历史读写、搜索 SQL（含 `ocrText` 联合匹配）、置顶与保留策略清理；[ClipboardOCRIndexer.swift](ClipboardOCRIndexer.swift) 在低优先级串行队列为历史图片执行后台 Vision OCR 索引并提供图片快捷动作；[ClipboardTemplateStore.swift](ClipboardTemplateStore.swift) 保存常用模板并渲染 `{{变量}}`；[ClipboardThumbnailCache.swift](ClipboardThumbnailCache.swift) 在后台解码 56pt 缩略图并用 NSCache 缓存；[PasteboardMonitor.swift](PasteboardMonitor.swift) 轮询 NSPasteboard、去重后入库，并在粘贴期间暂停录制。

[返回 Clipboard](../README.md) · [工程结构](../../../README.md)
