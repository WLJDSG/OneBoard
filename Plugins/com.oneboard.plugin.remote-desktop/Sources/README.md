# 远程桌面插件入口

本目录在 OneBoard 进程内呈现设置页并管理本次启动的独立会话应用。

- [RemoteDesktopPlugin.swift](RemoteDesktopPlugin.swift) 注册原生插件入口、设置页与启停回调。
- [RemoteDesktopLauncher.swift](RemoteDesktopLauncher.swift) 校验宿主、插件和会话引擎的签名、固定路径及团队标识。由宿主按需启动子进程，核对运行实例并在停用时结束它。桥接快捷搜索、启动台与文件暂存，使用子进程专属管道传递快捷搜索窗口编号以便移动端聚焦。
- [StandbyRestoreCheck.swift](StandbyRestoreCheck.swift) 只读检查共享待命恢复标记，供宿主插件在满足条件时静默恢复待命。
