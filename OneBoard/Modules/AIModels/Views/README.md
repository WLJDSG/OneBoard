# AIModels · Views

搭建账号中心、模型与供应商设置、选型器和额度组件，只通过 ViewModel 与服务层读写状态。

## 文件

- [AIAccountsHubView.swift](AIAccountsHubView.swift) — 账号中心：平台总览骨架、平台切换栏与自定义 API 供应商管理。
- [AIAccountsHubView+PlatformCards.swift](AIAccountsHubView+PlatformCards.swift) — 各平台总览卡片（Codex、Claude、Gemini、WorkBuddy、DeepSeek、自定义 API）及状态详情组件。
- [AIConfiguredModelPicker.swift](AIConfiguredModelPicker.swift) — 内置 AI 功能的统一模型/账号选型器骨架与搜索过滤逻辑。
- [AIConfiguredModelPicker+Cards.swift](AIConfiguredModelPicker+Cards.swift) — 选型器弹窗内容、引擎行与各账号/供应商展开卡片。
- [AIConfiguredModelPicker+Loading.swift](AIConfiguredModelPicker+Loading.swift) — 选型器模型列表异步拉取、合并与额度描述格式化。
- [AIModelComboBox.swift](AIModelComboBox.swift) — 可选择或手输模型 ID 的 NSComboBox 封装。
- [AIModelSettingsSheets.swift](AIModelSettingsSheets.swift) — 模板库选择弹窗与 Antigravity 官方账号卡片。
- [AIModelSettingsView.swift](AIModelSettingsView.swift) — 模型设置主页与工具供应商切换区域。
- [AIProviderEditorView.swift](AIProviderEditorView.swift) — 供应商编辑器，只保留 Key、Base URL 和支持模型列表，不暴露默认模型/高级兼容项，API 供应商不提供 DeepSeek。
- [AIProviderSettingsCard.swift](AIProviderSettingsCard.swift) — 供应商卡片：额度、快捷模型与切换/编辑操作。
- [AIQuotaUnifiedComponents.swift](AIQuotaUnifiedComponents.swift) — 额度圆环、进度条、余额指标等复用组件。
- [ClaudeAccountSettingsView.swift](ClaudeAccountSettingsView.swift) — Claude 官方账号列表与重新授权管理。
- [ClaudeOAuthAccountView.swift](ClaudeOAuthAccountView.swift) — 添加 Claude Code 账号的浏览器授权表单。

[返回 AIModels](../README.md) · [工程结构](../../../README.md)
