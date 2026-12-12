# LocalIntelligence · Services

负责硬件分级评估、本地/云端推理切换（含云端 L1 强制脱敏与每日上限）、电脑空闲自动整理调度与屏幕记忆本地语义嵌入。

## 文件

- [IntelligenceBackendRouter.swift](IntelligenceBackendRouter.swift) — `IntelligenceEngineMode`、`AppleSiliconHardwareProfile` 与双引擎统一推理路由 `IntelligenceBackendRouter`（支持 MLX 原生与 Ollama）。
- [LocalMLXLLMRunner.swift](LocalMLXLLMRunner.swift) — 基于 `MLXLLM` / `MLXLMCommon` 的本地进程内文本生成推理器，直接复用本地 MLX 模型目录并在空闲后自动卸载。
- [LocalModelManager.swift](LocalModelManager.swift) — 本地 MLX 模型统一目录（`~/Library/Application Support/OneBoard/Models`）、重装自动校验复用与确认后后台下载。
- [ScreenMemorySemanticEmbedder.swift](ScreenMemorySemanticEmbedder.swift) — bge-small-zh-v1.5 本地语义嵌入（MLX fp16，约 96MB 按需下载、hf-mirror 镜像回退、空闲 5 分钟自动卸载）；向量编解码与余弦相似度工具。自 `Modules/ScreenMemory` 迁入。
- [ScreenMemoryBERTEncoder.swift](ScreenMemoryBERTEncoder.swift) — BERT encoder 的 MLXNN 实现（embedding + transformer 层 + CLS 池化 + L2 归一化），加载 HuggingFace safetensors 并做键名映射。
- [ScreenMemoryWordPieceTokenizer.swift](ScreenMemoryWordPieceTokenizer.swift) — BERT 中文 WordPiece 分词器，行为对齐 HF BertTokenizer（小写化、CJK 加空格、贪心最长匹配、512 截断）。
- [LocalIntelligenceHostBridge.swift](LocalIntelligenceHostBridge.swift) — 宿主能力注入点：屏幕记忆问答/存储、空闲调度、应用索引与网页归档，由 `App/OneBoardModuleHooksBootstrap.swift` 装配，避免本 target 反向依赖 `OneBoardKit`。
- [IdleIntelligenceScheduler.swift](IdleIntelligenceScheduler.swift) — 零权限键鼠静默检测、电源/温控/内存压力门禁、屏幕记忆会话聚合分析与剪贴板语义打标；仍编译进 `OneBoardKit`，未纳入独立 target。

[返回 LocalIntelligence](../README.md)
