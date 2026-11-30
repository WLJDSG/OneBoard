# CloudSync · Services

配置快照的存储实现与同步流程。

本目录四个文件按存储与流程分工：[CloudConfigurationStore.swift](CloudConfigurationStore.swift) 用 CloudKit 私有库单条记录 `oneboard-configuration-v1` 读写快照；[FolderConfigurationStore.swift](FolderConfigurationStore.swift) 在用户授权的 iCloud Drive 目录写入加密文件（security-scoped 访问，密钥只留本机 SQLite）；[ICloudBackupStore.swift](ICloudBackupStore.swift) 固定 `iCloud Drive/app/oneboard` 备份目录，兼容早期根目录授权并生成显示路径；[ConfigurationSyncService.swift](ConfigurationSyncService.swift) 生成本机快照，按修改时间或 `preferRemote` 决定上传、应用或跳过。
存储统一由 `CloudConfigurationStoring` 抽象，FolderConfigurationStore 写入的文件名为 `OneBoard.configuration.encrypted`。

[返回 CloudSync](../README.md) · [工程结构](../../README.md)
