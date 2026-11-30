# AIModels · Services

承担供应商凭据与配置落盘、模型目录和额度请求、代理启停及用量统计，是模块唯一的执行与外部接口层。

## 文件
- [AIEndpointResolver.swift](AIEndpointResolver.swift) — 按协议把基础地址补全为推理端点或模型目录地址。
- [AIModelCatalogService.swift](AIModelCatalogService.swift) — 携带对应鉴权拉取模型目录并解析，不泄露 Key。
- [AIModelConfigurationWriter.swift](AIModelConfigurationWriter.swift) — 写入 Codex、Claude、Antigravity、WorkBuddy 客户端配置并支持备份恢复。
- [AIProviderSecretVault.swift](AIProviderSecretVault.swift) — 以 PrivateDataRepository 按供应商 ID 存取 API Key。
- [AIProviderStore.swift](AIProviderStore.swift) — 持久化供应商列表与各客户端的当前选择。
- [AIProviderUsageService.swift](AIProviderUsageService.swift) — 查询只读额度接口，生成并缓存额度快照。
- [AIProxyRuntime.swift](AIProxyRuntime.swift) — 组装启动快照、启停 oneboard-ai-proxy 并解析用量事件。
- [AIUsageStore.swift](AIUsageStore.swift) — 将代理上报的 token 计数写入 GRDB，按凭据聚合今日与累计用量。
- [AntigravityGeminiProxyServer.swift](AntigravityGeminiProxyServer.swift) — 本地 Gemini Native 与 OpenAI Chat 协议转换及代理服务。
- [ClaudeAccountAuthorization.swift](ClaudeAccountAuthorization.swift) — Claude Code 浏览器 OAuth/PKCE 授权、凭据刷新与存储。
- [ExternalProviderImporter.swift](ExternalProviderImporter.swift) — 从 cc-switch 数据库只读导入供应商，并提供命令行导入入口。
- [OfficialModelCatalog.swift](OfficialModelCatalog.swift) — 读取 Codex 本地缓存目录，不混入静态猜测型号。
- [OwnedProcessTermination.swift](OwnedProcessTermination.swift) — 先 terminate 再在宽限期后 SIGKILL 自有子进程。

[返回 AIModels](../README.md) · [工程结构](../../../README.md)
