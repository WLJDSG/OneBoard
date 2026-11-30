# Tests · CodexAccounts

Codex 官方账号回归：OAuth 与凭据存储、账号/工作区切换、状态与额度窗口，以及隔离文本桥。

## 文件
- [CodexAccountEditorViewModelTests.swift](CodexAccountEditorViewModelTests.swift) — 账号标题去空白，空值拒绝保存。
- [CodexAccountServiceTests.swift](CodexAccountServiceTests.swift) — OAuth 保存不改当前登录、同邮箱多工作区隔离、切换前关闭/续期/校验凭据、状态刷新不串工作区、删除与凭据缓存权限、额度失败恢复。
- [CodexAccountStatusServiceTests.swift](CodexAccountStatusServiceTests.swift) — 取消不误报额度失败、旧档案解码、用量转为剩余额度/重置次数、Pro 周窗口、刷新令牌轮换、运行中延迟刷新与工作区订阅隔离。
- [CodexApplicationLifecycleTests.swift](CodexApplicationLifecycleTests.swift) — 解析器只捕获 Codex App 的直接子进程。
- [CodexAuthCredentialStoreTests.swift](CodexAuthCredentialStoreTests.swift) — 读取强制文件模式、替换写私有 auth 文件并只备份一次、无效凭据不改配置。
- [CodexOAuthAuthorizerTests.swift](CodexOAuthAuthorizerTests.swift) — 构建官方 OAuth URL、接收回调并写入 auth 缓存；访问令牌缺工作区时从 ID Token 提取。
- [CodexQuotaWindowPresentationTests.swift](CodexQuotaWindowPresentationTests.swift) — 30 分钟/1 天/30 天窗口按实际时长显示小时或天，缺失不猜测，百分比保留。
- [CodexTextBridgeTests.swift](CodexTextBridgeTests.swift) — 账号/模型/旧供应商标识分离、凭据拒绝过期与工作区不符、模拟进程隔离账号、取消、真实账号按需运行。

[返回 Tests](../../README.md)
