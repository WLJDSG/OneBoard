# CodexAccounts · Services

OAuth 授权、凭据物化、额度查询、账号切换与隔离文本调用。

- [CodexAccountService.swift](CodexAccountService.swift) — 授权后落库、重命名、排序、删除，并编排切换：关闭 Codex、写入目标凭据、重新启动。
- [CodexAccountStatusService.swift](CodexAccountStatusService.swift) — 调 `chatgpt.com/backend-api` 的 usage、accounts/check、subscriptions，刷新额度与套餐，必要时刷新 token。
- [CodexAccountStore.swift](CodexAccountStore.swift) — 私有库/UserDefaults 持久化档案及 active、pending 账号 ID。
- [CodexApplicationStateProvider.swift](CodexApplicationStateProvider.swift) — 检测 Codex 是否运行，执行优雅退出与重新启动。
- [CodexAuthCacheFile.swift](CodexAuthCacheFile.swift) — `~/.codex/auth.json` 的存在性判断与读写。
- [CodexAuthCacheVault.swift](CodexAuthCacheVault.swift) — 在 SQLite 中按账号保存 `auth.json` 持久副本。
- [CodexAuthCredentialStore.swift](CodexAuthCredentialStore.swift) — 把选中账号凭据物化为 `auth.json`，并强制 Codex 配置改为 file 存储以避开系统钥匙串。
- [CodexOAuthAuthorizer.swift](CodexOAuthAuthorizer.swift) — 本机回调式 OAuth（PKCE）与浏览器授权会话。
- [CodexTextBridge.swift](CodexTextBridge.swift) — 用指定账号凭据调用 codex CLI 生成文本或列出模型，并支持按账号取消进程。

[返回 CodexAccounts](../README.md) · [工程结构](../../README.md)
