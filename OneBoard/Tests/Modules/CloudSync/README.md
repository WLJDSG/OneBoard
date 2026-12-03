# Tests · CloudSync

配置备份与日历基础回归：备份/恢复往返、备份目录解析、日历网格与本地化，以及长截图和翻译预设的配置项。

## 文件
- [CalendarAndBackupRegressionTests.swift](CalendarAndBackupRegressionTests.swift) — 每月固定六行、2026 中国节假日与节气、农历信息缓存、普通备份往返保留上一版本、快捷键默认值往返。
- [CloudBackupEnvelopeTests.swift](CloudBackupEnvelopeTests.swift) — E2EE 信封往返、恢复密钥解锁、错误密钥与篡改密文拒绝、恢复密钥格式。
- [CloudSyncAndCalendarTests.swift](CloudSyncAndCalendarTests.swift) — 周一/周日起始的日历网格、配置白名单键往返、长截图路由与不重叠拼接、翻译预设、云端配置删除保留额度缓存、未变化不重写备份、默认盘根与自定义目录解析。

[返回 Tests](../../README.md)
