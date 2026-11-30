# GeminiAccounts · Gemini 账号

负责 Google 官方 OAuth 授权、本机 Gemini CLI 凭据导入与切换，以及 Cloud Code Assist 模型额度查询。

## 阅读入口

- [GeminiAccountService.swift](Services/GeminiAccountService.swift)
- [GeminiAccountStatusService.swift](Services/GeminiAccountStatusService.swift)
- [GeminiAccountSettingsView.swift](Views/GeminiAccountSettingsView.swift)

## 代码归属

按规范化 Google 邮箱区分账号，OAuth 凭据保存在 OneBoard SQLite（`gemini_account_oauth`），不接入 macOS Keychain；本机活动凭据物化至 `~/.gemini/oauth_creds.json`。

额度自动刷新只读取已有登录态：账号缺少独立 token 时直接标记需重新登录，不启动 `agy`、不打开浏览器；只有用户显式点击“重新登录/添加账号”才进入浏览器授权。

切换隔离账号前先校验目标账号的独立 AGY token：旧账号缺少文件时按邮箱尝试从共享钥匙串回填；仍缺失则先完成一次显式登录再切换，避免只更新界面高亮而实际钥匙串仍是上一个账号。登录等待条必须提供授权链接与授权码输入，Agent 客户端页与 Gemini 账号页共用同一组件；浏览器前台且回调页标题属于 Antigravity 时，自动点击页面“复制到剪贴板”并提交授权码，失败回退手动粘贴。

- `Models/`：账号、额度分桶与 OAuth 凭据结构。
- `Services/`：Google OAuth 回调、SQLite 存储、本机凭据文件读写与额度查询。
- `ViewModels/`：页面状态、后台刷新与账号操作协调。
- `Views/`：设置页、浏览器授权弹窗与名称编辑弹窗。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[账号模型与工具](../../../docs/工程约束/账号模型与工具.md)。
