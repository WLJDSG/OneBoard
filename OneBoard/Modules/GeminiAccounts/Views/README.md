# GeminiAccounts · Views

Gemini 账号设置页、OAuth 添加窗口与资料编辑弹窗。

目录三个文件：[GeminiAccountSettingsView.swift](GeminiAccountSettingsView.swift) 展示账号列表、额度与 Antigravity 登录/安装横幅，并承载切换、刷新、删除与添加动作；[GeminiOAuthAccountView.swift](GeminiOAuthAccountView.swift) 是填写邮箱并跳转浏览器授权的添加窗口；[GeminiAccountEditorView.swift](GeminiAccountEditorView.swift) 编辑账号标题与可选的 Google Cloud Project ID。
添加按钮在 Antigravity CLI 安装或登录期间禁用，授权横幅也由 ViewModel 提供。

[返回 GeminiAccounts](../README.md) · [工程结构](../../README.md)
