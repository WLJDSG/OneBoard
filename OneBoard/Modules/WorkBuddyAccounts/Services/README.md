# WorkBuddyAccounts · Services

封装 WorkBuddy 官方接口、账号注册表、凭据存储和本机客户端切换。

- [WorkBuddyAccountService.swift](WorkBuddyAccountService.swift) — 编排网页登录、导入本机账号、增删改、切换、额度/签到刷新与签到动作。
- [WorkBuddyAccountStore.swift](WorkBuddyAccountStore.swift) — 保存账号列表、当前账号与自动签到开关，优先 SQLite，兼容 UserDefaults。
- [WorkBuddyDeviceAuthService.swift](WorkBuddyDeviceAuthService.swift) — state 登录、浏览器授权轮询、token 刷新与账号信息查询。
- [WorkBuddyCheckinService.swift](WorkBuddyCheckinService.swift) — 查询签到活动状态并领取每日签到。
- [WorkBuddyQuotaService.swift](WorkBuddyQuotaService.swift) — 拉取支付类型、额度提醒、用户资源及企业用量。
- [WorkBuddyCredentialVault.swift](WorkBuddyCredentialVault.swift) — 按账号 ID 把登录凭证存入 OneBoard SQLite，不接入 Keychain。

[返回 WorkBuddyAccounts](../README.md) · [工程结构](../../../README.md)
