# GeminiAccounts · Services

Google OAuth、凭据存储与物化、额度查询及 Antigravity CLI 接入。

- [GeminiOAuthAuthorizer.swift](GeminiOAuthAuthorizer.swift) — Google OAuth（PKCE）本机回调授权与浏览器会话。
- [GeminiCredentialVault.swift](GeminiCredentialVault.swift) — SQLite 保存 OAuth 凭据，读写 `~/.gemini/oauth_creds.json` 与 Antigravity token。
- [GeminiAccountStore.swift](GeminiAccountStore.swift) — 持久化档案、active 账号 ID 与 Antigravity 额度缓存。
- [GeminiAccountService.swift](GeminiAccountService.swift) — 授权落库、增删改排序、切换并物化本机 CLI 凭据、导入本机登录态。
- [GeminiAccountStatusService.swift](GeminiAccountStatusService.swift) — 经 Cloud Code Assist 查询套餐、项目与各模型剩余额度。
- [AntigravityCLIService.swift](AntigravityCLIService.swift) — 安装/定位 `agy` CLI、为账号准备隔离 HOME 并查询额度。
- [AntigravityCLIModels.swift](AntigravityCLIModels.swift) — Antigravity CLI 配额快照、错误与提供者协议定义
- [AntigravityCLIService+Subprocess.swift](AntigravityCLIService+Subprocess.swift) — Antigravity CLI 子进程调用与超时控制扩展
- [AntigravityCLIService+Parsing.swift](AntigravityCLIService+Parsing.swift) — 配额 JSON、登录链接与认证邮箱解析扩展
- [AntigravityKeychainTokenStore.swift](AntigravityKeychainTokenStore.swift) — 串行覆写 login keychain 的 CLI token，保证登录、查额度与还原成为原子区间。
- [AntigravityOAuthCodeAutoFill.swift](AntigravityOAuthCodeAutoFill.swift) — 授权回调页出现时自动点击“复制到剪贴板”并读取一次性授权码，失败时回退手动粘贴。

[返回 GeminiAccounts](../README.md) · [工程结构](../../README.md)
