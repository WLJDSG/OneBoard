# 样板间分页面源码

按 OneBoard 真实窗口形态组织的模块化高保真页面；后续新增功能时，直接在对应文件中增量扩展即可。

| 文件 | 覆盖窗口与模块 |
| --- | --- |
| [SettingsWindowPages.swift](SettingsWindowPages.swift) | 1:1 还原 4 大分组 15 个设置页 + 完整 6 行实体键盘「快捷键」页（含模块七） |
| [TextToolsWorkbenchPage.swift](TextToolsWorkbenchPage.swift) | 1:1 还原开发工具箱（含模块六新增 6 项真实交互本地开发工具） |
| [LauncherAndMenuBarPage.swift](LauncherAndMenuBarPage.swift) | 1:1 还原主菜单栏浮窗、可打字命令面板（含模块四）与全屏启动台 |
| [ClipboardAndShelfPage.swift](ClipboardAndShelfPage.swift) | 1:1 还原顶部剪贴板（含模块二 OCR 联动）与暗色刘海暂存区（含模块五批处理） |
| [ScheduleWidgetRecordingPage.swift](ScheduleWidgetRecordingPage.swift) | 1:1 还原日程待办、Mac 状态、待办小组件（模块三）、录屏后处理（模块一）与抓包/翻译入口 |

[返回源码目录](../README.md)
