# DeepSeekAccounts · Views

DeepSeek 账号设置页与新增/编辑弹窗。

目录仅一个文件：[DeepSeekAccountSettingsView.swift](DeepSeekAccountSettingsView.swift) — `DeepSeekAccountSettingsView` 复用 `AccountSettingsPageTemplate` 展示账号列表、余额、本地 Token 用量、查看平台用量/接入 Agent 客户端/刷新/编辑/删除菜单；同文件的 `DeepSeekAccountEditorView` 提供新增与修改标题、API Key 的表单。删除账号会同时移除同 Key 的 Codex/Claude Code/Antigravity 连接，编辑 Key 会同步这些连接。
DeepSeek 只在此页管理，自定义 API 页不再出现 DeepSeek 供应商。

[返回 DeepSeekAccounts](../README.md) · [工程结构](../../README.md)
