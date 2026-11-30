# CodexAccounts · Views

Codex 账号设置页、OAuth 添加窗口与名称编辑弹窗。

目录三个文件：[CodexAccountSettingsView.swift](CodexAccountSettingsView.swift) 展示账号列表、额度与切换入口，并承载等待授权的横幅、删除确认和添加动作；[CodexOAuthAccountView.swift](CodexOAuthAccountView.swift) 是填写邮箱并跳转浏览器授权的添加窗口；[CodexAccountEditorView.swift](CodexAccountEditorView.swift) 只编辑账号名称。
设置页与 OAuth 窗口共用 `CodexAccountViewModel.shared`。

[返回 CodexAccounts](../README.md) · [工程结构](../../README.md)
