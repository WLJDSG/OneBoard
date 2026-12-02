# Updates Tests

覆盖版本解析、GitHub Releases 拉取与跨版本合并、6 小时自动检查与跳过策略的单元测试。

## 文件
- [AppVersionTests.swift](AppVersionTests.swift) — 语义化版本解析与比较测试。
- [GitHubReleaseClientTests.swift](GitHubReleaseClientTests.swift) — Mock GitHub API 解析、草稿过滤、增量日志与 ETag 测试。
- [AppUpdateCoordinatorTests.swift](AppUpdateCoordinatorTests.swift) — 6 小时定时检查、手动/自动触发与跳过版本逻辑测试。
- [AppUpdateInstallerTests.swift](AppUpdateInstallerTests.swift) — 自更新替换脚本安全退出保护、SHA-256 解析与原地替换路径校验测试。

[返回 Tests · Modules](../README.md)
