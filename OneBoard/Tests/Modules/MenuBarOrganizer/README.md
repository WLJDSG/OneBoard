# Tests · MenuBarOrganizer

菜单栏管理模块回归：引擎宿主迁移、状态项布局与启动恢复写入。

## 文件
- [MenuBarOrganizerHostTests.swift](MenuBarOrganizerHostTests.swift) — 采用时保留旧布局与其他偏好；首次采用使用原生控件位置；不支持系统不迁移/不标记；启用与重试保持稳定诊断和已保存配置。
- [MenuBarStartupRecoveryTests.swift](MenuBarStartupRecoveryTests.swift) — 仅移除禁用的外部关联且修复幂等、用户 disallow 与数字布尔不被覆盖、未知/重复记录停止、备份失败不写入、并发不覆盖、写后校验、偏好服务只写跟踪键。

[返回 Tests](../../README.md)
