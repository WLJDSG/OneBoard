# Tests · Core

基础设施层回归：外观切换揭幕遮罩与私有数据仓储（SQLite/Keychain 迁移）。

## 文件
- [AppearanceRevealTests.swift](AppearanceRevealTests.swift) — 切换时旧外观覆盖内容、下一主队列轮次揭幕、最新点击拥有遮罩。
- [PrivateDataRepositoryTests.swift](PrivateDataRepositoryTests.swift) — SQLite 私密库持久化凭据（无需 Keychain）、应用密钥迁入 SQLite、外部供应商导入与展示元数据持久化。
- [FeaturePluginAndEventBusTests.swift](FeaturePluginAndEventBusTests.swift) — 领域事件总线发布/订阅、微内核插件幂等注册与截图选区状态机流转。
- [ProcessRunnerTests.swift](ProcessRunnerTests.swift) — 外部子进程标准输出/错误捕获与超时自动终止。

[返回 Tests](../README.md)
