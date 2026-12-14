# Modules/AiHub

AI Hub 独立代理引擎与供应商端点管理服务（`isolatedProcess` 级）。

## 文件

- `AiHubProxyService.cs`：经 `ResourceManager.Processes` 按需启停 `oneboard-proxy.exe`（Windows Job Object 防僵尸），并预置本机 Ollama/LM Studio 自动发现配置。
