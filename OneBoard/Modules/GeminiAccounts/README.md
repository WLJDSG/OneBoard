# GeminiAccounts · Gemini 账号

负责 Google 官方 OAuth 授权、本机 Gemini CLI 凭据导入与切换，以及 Cloud Code Assist 模型额度查询。

## 阅读入口

- [GeminiAccountService.swift](Services/GeminiAccountService.swift)
- [GeminiAccountStatusService.swift](Services/GeminiAccountStatusService.swift)
- [GeminiAccountSettingsView.swift](Views/GeminiAccountSettingsView.swift)

## 代码归属

按规范化 Google 邮箱区分账号，OAuth 凭据保存在 OneBoard SQLite（`gemini_account_oauth`），不接入 macOS Keychain；本机活动凭据物化至 `~/.gemini/oauth_creds.json`。

- `Models/`：账号、额度分桶与 OAuth 凭据结构。
- `Services/`：Google OAuth 回调、SQLite 存储、本机凭据文件读写与额度查询。
- `ViewModels/`：页面状态、后台刷新与账号操作协调。
- `Views/`：设置页、浏览器授权弹窗与名称编辑弹窗。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[账号模型与工具](../../../docs/工程约束/账号模型与工具.md)。
