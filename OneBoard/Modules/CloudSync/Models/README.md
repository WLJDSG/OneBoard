# CloudSync · Models

配置备份快照的数据结构与参与备份的键清单。

目录仅一个文件：[ConfigurationSnapshot.swift](ConfigurationSnapshot.swift) — 定义 `ConfigurationSnapshot`（schema 版本、修改时间、standard/shared UserDefaults 原始数据、私有记录、应用状态）与 `ConfigurationSnapshotCodec` 的键白名单；解码时只取白名单偏好，设备目录授权等本机状态不随快照迁移。
`standardKeys` 只列出允许跨机迁移的偏好项，新增配置需同步登记。

[返回 CloudSync](../README.md) · [工程结构](../../README.md)
