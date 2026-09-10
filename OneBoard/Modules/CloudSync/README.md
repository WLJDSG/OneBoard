# CloudSync · 配置备份

管理目录连接、iCloud 配置备份、快照生成和恢复。

## 阅读入口

- [ConfigurationSyncService.swift](Services/ConfigurationSyncService.swift)
- [ConfigurationSnapshot.swift](Models/ConfigurationSnapshot.swift)

## 代码归属

当前是配置备份，不是实时多端数据库同步；设备目录授权不随配置迁移。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[权限与备份](../../../docs/工程约束/权限与备份.md)。
