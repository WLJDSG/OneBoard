# FileStaging · Views

文件暂存悬浮窗、刘海暂存架与相关设置界面。

- [FileDropTarget.swift](FileDropTarget.swift) — 用 Finder 原生拖放协议在非激活面板接收文件 URL；拖出时回报会话开始与结束。
- [FileProcessingWindow.swift](FileProcessingWindow.swift) — 独立“文件处理”窗口：选择暂存文件、执行压缩/抽音频/合并/打包/清 EXIF，结果可拖出或另存。
- [FileSettingsView.swift](FileSettingsView.swift) — 「文件与访达」设置页：整合访达右键菜单、新建文件类型（含桌面新建）、文件暂存区与应用卸载残留清理。
- [FileStagingImage.swift](FileStagingImage.swift) — 暂存文件的缩略图与预览图，旧数据在后台限尺寸解码。
- [FileStagingView.swift](FileStagingView.swift) — 独立文件暂存悬浮窗的列表、删除与关闭。
- [LanDropSheetView.swift](LanDropSheetView.swift) — 局域网扫码互传桥浮窗与窗口管理器（二维码、倒计时、网卡切换与接收清单）。
- [NotchPomodoroPillWindow.swift](NotchPomodoroPillWindow.swift) — 刘海里番茄钟 pill 的 NSPanel 与显隐管理。
- [NotchShelfView.swift](NotchShelfView.swift) — 刘海暂存架的展开视图，支持拖入、拖出与分享。

[返回 FileStaging](../README.md) · [工程结构](../../README.md)
