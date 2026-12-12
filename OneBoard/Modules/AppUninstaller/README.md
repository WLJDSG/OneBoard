# AppUninstaller · 应用卸载残留清理

双路监听 `/Applications`、`~/Applications` 与 `~/.Trash` 并预缓存已安装 `.app` 元数据，在应用被移入废纸篓时自动扫描用户库、系统 `/Library` 与 Darwin 临时缓存目录中的关联残留文件及 TCC 系统隐私权限，弹出紧凑浮窗供用户一键移入废纸篓（`/Library` 系统项通过 macOS 管理员/触控 ID 授权移入废纸篓）并重置权限。

编译为独立 SwiftPM target `OneBoardAppUninstaller`，只依赖 `OneBoardCore`、`OneBoardDesignSystem` 与 GRDB（读取第三方 App 自带 SQLite 数据库）。磁盘访问权限等宿主能力经 `OneBoardModuleHooks` 注入，不反向依赖 `OneBoardKit`；`Core/OneBoardCoreExports.swift` 将本模块再导出给 `OneBoardKit`。

| 文件 | 用途 |
| --- | --- |
| [AppUninstallerModels.swift](AppUninstallerModels.swift) | 残留文件、隐私权限与清理结果模型定义 |
| [AppLeftoverScanner.swift](AppLeftoverScanner.swift) | Bundle ID / 嵌套扩展 / 共享文件列表 / Darwin 缓存目录扫描器与用户级/管理员级清理器 |
| [AppTrashSentinel.swift](AppTrashSentinel.swift) | 基于 `FSEvents` 的应用目录 + 废纸篓双路监听、元数据预缓存与防覆盖更新误触发守卫 |
| [AppUninstallerView.swift](AppUninstallerView.swift) | 卸载残留清理浮窗与「文件与 Finder」设置页配置卡片 |

[返回功能模块](../README.md)
