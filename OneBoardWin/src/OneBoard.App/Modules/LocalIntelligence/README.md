# Modules/LocalIntelligence

Windows 本地智能、模型管理与屏幕记忆模块（仅独立子进程或外部服务推理，低电量自动降频）。

## 文件

- `LocalIntelligenceService.cs`：统一管理本地推理引擎探测、屏幕记忆 FTS5 索引与 `PowerManager` 电池降频策略。
- `HardwareAndModelManager.cs`：通过 `nvcuda.dll` / `vulkan-1.dll` 探测 GPU 加速层级（CUDA → Vulkan → CPU）、TCP 探测本机 Ollama（`11434`）/ LM Studio（`1234`）以及 `%LOCALAPPDATA%\OneBoard\models\` 按需模型 SHA-256 校验管理。
