# Sources · 应用卸载残留清理插件源码

| 文件 | 职责 |
| --- | --- |
| [AppUninstallerPluginEntry.swift](AppUninstallerPluginEntry.swift) | 原生插件入口类（实现 `OneBoardNativePluginEntryPoint`，响应启停并提供 `file.cleanupCard` 设置卡片） |
| [ApplicationIdentityCache.swift](ApplicationIdentityCache.swift) | 限量存储应用名称和图标缩略图，按应用标识清除过期或已清理的记录 |
| [InstalledComponents.swift](InstalledComponents.swift) | 识别应用、输入法、嵌套扩展和辅助程序的宿主，供卸载扫描、残留排除和清理前复查共用 |
| [ApplicationCatalog.swift](ApplicationCatalog.swift) | 串行枚举应用、查找残留候选及卸载前复核 |
| [ApplicationManager.swift](ApplicationManager.swift) | 独立窗口、筛选状态、扫描取消与卸载协调 |
| [ApplicationManagerView.swift](ApplicationManagerView.swift) | 应用列表、容量统计、文件与授权选择 |
| [AppUninstallerModels.swift](AppUninstallerModels.swift) | 残留文件、隐私权限与清理报告模型 |
| [AppLeftoverScanner.swift](AppLeftoverScanner.swift) | 残留目录扫描器（原生 `SQLite3` 只读查询 TCC.db）与用户级/特权清理器 |
| [OneBoardUninstallerHelper.swift](OneBoardUninstallerHelper.swift) | 独立受限特权 Helper 与 Touch ID 校验（白名单 TCC 重置与 `/Library` 移入废纸篓） |
| [AppTrashSentinel.swift](AppTrashSentinel.swift) | 基于 `FSEvents` 的应用目录与废纸篓监听、元数据预缓存与防覆盖更新误触发守卫 |
| [AppUninstallerView.swift](AppUninstallerView.swift) | 卸载残留清理浮窗与「文件与访达」设置页配置卡片 |

[返回插件说明](../README.md)
