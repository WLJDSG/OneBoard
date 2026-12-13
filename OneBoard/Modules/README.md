# 功能模块

按用户功能划分代码。每个模块说明职责、入口与协作边界；小模块保留平铺结构，大模块按 Models、Services、ViewModels、Views 分层，不为统一外观创建空目录。

| 模块 | 职责 |
| --- | --- |
| [CloudSync · 配置备份](CloudSync/README.md) | 管理目录连接、iCloud 配置备份、快照生成和恢复。 |
| [Updates · 软件更新](Updates/README.md) | 基于 GitHub Releases 检查更新、展示更新日志并下载校验替换应用。 |

[返回工程结构](../README.md)
