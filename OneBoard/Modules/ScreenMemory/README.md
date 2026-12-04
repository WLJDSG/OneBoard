# ScreenMemory · 回想（原屏幕时光机）

产品名「回想」（Recall）：本机记忆管家——自动记忆你看过的画面、文件与剪贴板，问一句直接给答案。事件驱动低功耗关键帧采集（多显示器、SCShareableContent 过滤器缓存）、HEIC 压缩 + AES-256-GCM 加密存储、SQLite v15 FTS5 + 双层语义向量（bge/MLX → hash bucket）混合检索、输入文本落盘脱敏、多层隐私护栏与 Local RAG 记忆抽答案。

## 目录

- [Models/](Models/README.md) — 关键帧与会话记录模型、自然语言查询解析器、感知哈希、主色调分类与轻量向量编码器。
- [Services/](Services/README.md) — SQLite 存储/FTS5 混合检索引擎与低功耗事件驱动采集调度器。
- [Views/](Views/README.md) — 独立屏幕时光机时间轴与语义搜索窗口。

[返回功能模块](../README.md)
