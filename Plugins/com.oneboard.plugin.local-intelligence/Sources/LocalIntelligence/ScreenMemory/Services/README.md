# Services

com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services 目录源码与资源。

## 内容

- [FileImageChannel.swift](FileImageChannel.swift) 用带长度限制和超时的本地套接字传输图片及文字。
- [FileImageWorkerClient.swift](FileImageWorkerClient.swift) 管理识别进程的启动、批内复用和超时恢复。
- `ScreenMemoryWindowPolicy.swift` 核对可采集窗口身份、敏感输入和排除清单。
- `ScreenMemoryCaptureScheduler.swift`
- `ScreenMemoryClipboardBridge.swift`
- `ScreenMemoryEntityExtractor.swift`
- `ScreenMemoryFileIndexer+HotspotWatcher.swift`
- `ScreenMemoryFileIndexer+TextExtraction.swift`
- `ScreenMemoryFileIndexer.swift`
- `ScreenMemoryImageIndex.swift`：本机图片缩略解码、中英文 OCR 和画面分类。
- `ScreenMemoryFileVault.swift`
- `ScreenMemoryQAComposer.swift`
- `ScreenMemoryQueryExpansion.swift`
- `ScreenMemoryStore+FileIndex.swift`
- `ScreenMemoryStore+KnowledgeAndRetention.swift`
- `ScreenMemoryStore+Search.swift`
- `ScreenMemoryStore.swift`
- `ScreenMemoryTextIndex.swift`
- `ScreenMemoryThumbnailCache.swift`
- `WebArchiveService+Capture.swift`
- `WebArchiveService+DOMScript.swift`
- `WebArchiveService.swift`
