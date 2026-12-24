# 远程桌面插件入口

本目录在 OneBoard 进程内呈现设置页并管理本次启动的独立会话应用。

- [RemoteDesktopPlugin.swift](RemoteDesktopPlugin.swift) 注册原生插件入口、设置页与启停回调。
- [RemoteDesktopSettingsView.swift](RemoteDesktopSettingsView.swift) 在 OneBoard 设置页内嵌完整的 4 选项卡远程桌面管理界面（设备 / 外出待机 / 安全与网络 / 连接记录）。
- [RemoteDesktopSettingsSheets.swift](RemoteDesktopSettingsSheets.swift) 提供内嵌的添加设备、设备权限与连接审批弹窗。
- [RemoteDesktopLauncher.swift](RemoteDesktopLauncher.swift) 校验宿主、插件和会话引擎的签名、固定路径及团队标识；以 `--embedded-ui` 后台模式启动子进程并通过私有 `0600` Unix Domain Socket（强校验对端 PID 与 Token）双向同步状态快照与用户操作。
- [StandbyRestoreCheck.swift](StandbyRestoreCheck.swift) 只读检查共享待命恢复标记，供宿主插件在满足条件时静默恢复待命。
