# Tests · AIModels

模型与供应商回归：模型选择/手动输入、Codex/Claude/Antigravity 配置写入、本地代理协议转换、额度展示与用量统计。

## 文件
- [AIConfiguredModelSelectionTests.swift](AIConfiguredModelSelectionTests.swift) — 只有已配置且带凭据的模型可被选择。
- [AIModelAntigravityWriterTests.swift](AIModelAntigravityWriterTests.swift) — agy CLI 写入保留 settings.json 未知字段、env.sh 仅存占位密钥、zshrc 受管块幂等。
- [AIModelComboBoxTests.swift](AIModelComboBoxTests.swift) — 选择目录模型更新绑定；无目录时可手动输入模型。
- [AIModelConfigurationWriterTests.swift](AIModelConfigurationWriterTests.swift) — Codex/Claude 切换保留未知配置、代理占位与快照、备份恢复、符号链接拒绝及旧档案解码（含 AIProviderStoreTests）。
- [AIModelSwitcherViewModelTests.swift](AIModelSwitcherViewModelTests.swift) — Codex 切换重启/失败回滚、Antigravity 代理互斥、各客户端活跃 ID 隔离、克隆草稿与快捷切换。
- [AIProviderQuotaErrorPresentationTests.swift](AIProviderQuotaErrorPresentationTests.swift) — 刷新失败保留缓存额度并显示真实错误与快照时间，成功清除错误。
- [AIProviderUsageTests.swift](AIProviderUsageTests.swift) — 额度端点与根路径余额、Sub2API/DeepSeek 用量、凭据分组去重、代理事件持久化与翻译 token 统计。
- [AntigravityGeminiProxyTests.swift](AntigravityGeminiProxyTests.swift) — Gemini Native 与 OpenAI Chat 的请求/响应/流式转换、鉴权与 token 校验。
- [ProviderExperienceRegressionTests.swift](ProviderExperienceRegressionTests.swift) — 目录与推理端点区分、翻译完整 URL、设置页不移动窗口、手动额度端点与进程退出等待。

[返回 Tests](../../README.md)
