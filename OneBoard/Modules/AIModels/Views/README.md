# AIModels · Views

搭建账号中心、模型与供应商设置、选型器和额度组件，只通过 ViewModel 与服务层读写状态。

## 文件

- [AIAccountsHubView.swift](AIAccountsHubView.swift) — 账号中心：平台总览及各供应商账号入口。
- [AIConfiguredModelPicker.swift](AIConfiguredModelPicker.swift) — 内置 AI 功能的统一模型/账号选型器。
- [AIModelComboBox.swift](AIModelComboBox.swift) — 可选择或手输模型 ID 的 NSComboBox 封装。
- [AIModelSettingsView.swift](AIModelSettingsView.swift) — 模型设置主页、供应商编辑器与模板库面板。
- [AIProviderSettingsCard.swift](AIProviderSettingsCard.swift) — 供应商卡片：额度、快捷模型与切换/编辑操作。
- [AIQuotaUnifiedComponents.swift](AIQuotaUnifiedComponents.swift) — 额度圆环、进度条、余额指标等复用组件。
- [ClaudeAccountSettingsView.swift](ClaudeAccountSettingsView.swift) — Claude 官方账号列表与重新授权管理。
- [ClaudeOAuthAccountView.swift](ClaudeOAuthAccountView.swift) — 添加 Claude Code 账号的浏览器授权表单。

[返回 AIModels](../README.md) · [工程结构](../../../README.md)
