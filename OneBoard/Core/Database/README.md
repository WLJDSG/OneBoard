# Core · Database

管理 GRDB 数据库队列、迁移执行与敏感配置持久化。

[DatabaseManager.swift](DatabaseManager.swift) 初始化 Application Support 下的数据库，按顺序注册并执行迁移，并把数据库文件权限收紧为 0600；[PrivateDataRepository.swift](PrivateDataRepository.swift) 读写 `private_records` 与 `application_state`，支持配置导出/导入；[ApplicationSecretStore.swift](ApplicationSecretStore.swift) 用 `application_secret` 命名空间保存 API Key 等敏感值，并迁移旧 UserDefaults 键。[Migrations/](Migrations/README.md) 存放建表与改表迁移。

迁移注册顺序以 `DatabaseManager.initialize()` 为准；业务存储复用 `queue` 的异步接口，不直接持有连接。

[返回 Core](../README.md) · [工程结构](../../README.md)
