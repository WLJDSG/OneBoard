# LocalIntelligence · Services

负责硬件分级评估、本地/云端推理切换（含云端 L1 强制脱敏与每日上限）以及电脑空闲自动整理调度。

## 文件

- [IntelligenceBackendRouter.swift](IntelligenceBackendRouter.swift) — `IntelligenceEngineMode`、`AppleSiliconHardwareProfile` 与双引擎统一推理路由 `IntelligenceBackendRouter`（支持 MLX 原生与 Ollama）。
- [LocalMLXLLMRunner.swift](LocalMLXLLMRunner.swift) — 基于 `MLXLLM` / `MLXLMCommon` 的本地进程内文本生成推理器，直接复用本地 MLX 模型目录并在空闲后自动卸载。
- [IdleIntelligenceScheduler.swift](IdleIntelligenceScheduler.swift) — 零权限键鼠静默检测、电源/温控/内存压力门禁、屏幕记忆会话聚合分析与剪贴板 `v16` 语义打标。
- [LocalModelManager.swift](LocalModelManager.swift) — 本地 MLX 模型统一目录（`~/Library/Application Support/OneBoard/Models`）、重装自动校验复用与确认后后台下载。

[返回 LocalIntelligence](../README.md)
