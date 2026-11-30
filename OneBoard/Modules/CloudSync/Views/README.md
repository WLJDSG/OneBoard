# CloudSync · Views

iCloud 配置备份的设置页界面。

目录仅一个文件：[CloudSyncSettingsView.swift](CloudSyncSettingsView.swift) — 提供备份开关、iCloud Drive 目录授权与更换、手动同步与恢复按钮；恢复前弹出确认，目录连接错误就地提示，具体动作交由 `CloudSyncViewModel`。
开启前先确认目录授权，未连接时先走目录选择。

[返回 CloudSync](../README.md) · [工程结构](../../README.md)
