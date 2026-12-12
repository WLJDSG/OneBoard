# ScreenMemory · Services

负责屏幕时光机的数据库持久化、混合检索、自动滚动清理、低功耗事件驱动采集、文件索引与帧文件加密。

本地语义嵌入引擎（Embedder / BERT Encoder / WordPiece Tokenizer）已迁至 [Modules/LocalIntelligence/Services](../../LocalIntelligence/Services/README.md)，与 MLX 依赖一起编译进 `OneBoardLocalIntelligence`。

## 文件

- [ScreenMemoryStore.swift](ScreenMemoryStore.swift) — SQLite `v15_screen_memory` 迁移（v17 中文 bigram 索引、v18 多显示器列、v19 语义向量表）、FTS5 + 双通道向量混合检索（模型语义命中 / hash bucket 词袋 / FTS bm25，含语义联想、近似匹配与零结果双层兜底）、会话聚合、最近 N 分钟抹除与过期帧清理。
- [ScreenMemoryStore+Search.swift](ScreenMemoryStore+Search.swift) — 混合检索、实体召回与语义重排扩展
- [ScreenMemoryStore+FileIndex.swift](ScreenMemoryStore+FileIndex.swift) — 文件分块索引、清理与摘要提炼查询扩展
- [ScreenMemoryStore+KnowledgeAndRetention.swift](ScreenMemoryStore+KnowledgeAndRetention.swift) — L3 个人知识库 CRUD 与 L1/L2 分层清理扩展
- [ScreenMemoryCaptureScheduler.swift](ScreenMemoryCaptureScheduler.swift) — 事件驱动关键帧采集、SCShareableContent 过滤器缓存、dHash 去重、listen-only CGEventTap 全局输入意图、多显示器逐屏采集、urlOrPath 解析、OneBoard 自身/密码框/无痕窗口/黑名单隐私过滤与带积压上限的后台 Vision OCR 队列。
- [ScreenMemoryFileIndexer.swift](ScreenMemoryFileIndexer.swift) — 文件索引主流程：范围展开、候选收集、分块与增量入库、PDF 重扫标记。
- [ScreenMemoryFileIndexer+TextExtraction.swift](ScreenMemoryFileIndexer+TextExtraction.swift) — 各格式文本抽取（PDF / Office / 纯文本）与分块清洗扩展。
- [ScreenMemoryFileIndexer+HotspotWatcher.swift](ScreenMemoryFileIndexer+HotspotWatcher.swift) — 热点目录 FSEvents 监听与单文件大小门禁触发增量索引。
- [ScreenMemoryFileVault.swift](ScreenMemoryFileVault.swift) — 帧图片 AES-256-GCM 落盘加密（CryptoKit），密钥保存在本机 Keychain，读取时解密；历史明文帧经 isEncrypted 标记兼容。
- [ScreenMemoryTextIndex.swift](ScreenMemoryTextIndex.swift) — 中文 bigram 切分、口语词过滤、FTS 表达式与文本重叠度计算，以及查询近似匹配（前缀扩展 + 单字容错）与编辑距离。
- [ScreenMemoryQueryExpansion.swift](ScreenMemoryQueryExpansion.swift) — 离线语义联想词表与 AI 联想词清洗（剥序号/引号、去重、剔原词）：搜 ai 联想 gemini/chatgpt 等强相关词，词表先行、AI 补充。
- [ScreenMemoryThumbnailCache.swift](ScreenMemoryThumbnailCache.swift) — 后台解码的缩略图缓存（ImageIO + NSCache），加密帧先解密再解码，避免列表滚动时同步处理全尺寸 HEIC。
- [WebArchiveService.swift](WebArchiveService.swift) — 网页去噪离线归档服务主流程：目录与 URL 规范化、YAML front matter、主归档入口与知识库入库/撤销。
- [WebArchiveService+Capture.swift](WebArchiveService+Capture.swift) — 三级采集（浏览器 DOM / URLSession / 剪贴板）、SPA 离屏 WKWebView 渲染、配图离线本地化与辅助工具。
- [WebArchiveService+DOMScript.swift](WebArchiveService+DOMScript.swift) — 页面去噪与 DOM-to-Markdown 注入脚本。

[返回 ScreenMemory](../README.md)
