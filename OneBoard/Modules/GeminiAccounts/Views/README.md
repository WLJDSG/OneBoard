# GeminiAccounts · Views

Gemini 账号设置页、OAuth 添加窗口与资料编辑弹窗。

目录四个文件：[GeminiAccountSettingsView.swift](GeminiAccountSettingsView.swift) 展示账号列表、额度与 Antigravity 安装横幅，并承载切换、刷新、删除与添加动作；[GeminiOAuthAccountView.swift](GeminiOAuthAccountView.swift) 是填写邮箱并跳转浏览器授权的添加窗口；[GeminiAccountEditorView.swift](GeminiAccountEditorView.swift) 编辑账号标题与可选的 Google Cloud Project ID；[AntigravityLoginSheet.swift](AntigravityLoginSheet.swift) 是 Antigravity CLI 登录的独立授权弹层，承载授权链接、自动抓取授权码与手动粘贴。
添加按钮在 Antigravity CLI 安装或登录期间禁用；安装状态仍由页面内提示展示，登录改为弹层。

[返回 GeminiAccounts](../README.md) · [工程结构](../../README.md)
