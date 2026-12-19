# 样板间分页面源码

按 OneBoard 真实窗口形态组织的模块化高保真页面；改版时在对应文件中增量更新并标记迭代状态，上线后统一收敛回「已上线」基线。

| 文件 | 覆盖窗口与模块 |
| --- | --- |
| [SettingsWindowPages.swift](SettingsWindowPages.swift) | 1:1 还原 4 大分组 14 个设置页（含「启动与交互」「通用」、本地知识库、数据与备份及实体键盘快捷键页及绑定窗口预览） |
| [AppearanceThemePrototypePage.swift](AppearanceThemePrototypePage.swift) | 1:1 还原「外观与主题」设置页、主题预设与样式微调、插件声明式设置页示例 |
| [ContextMenuSettingsPage.swift](ContextMenuSettingsPage.swift) | 1:1 还原合并后的「文件与访达」设置页（访达右键菜单、新建文件类型、文件暂存区与卸载残留清理） |
| [LocalKnowledgeBasePage.swift](LocalKnowledgeBasePage.swift) | 1:1 还原「回想 / 个人知识库 / 文件与范围」三标签窗口与本机问答/知识库详情布局 |
| [TextToolsWorkbenchPage.swift](TextToolsWorkbenchPage.swift) | 1:1 还原开发工具箱（3 分类手风琴侧栏及离线本地开发工具交互） |
| [LauncherAndMenuBarPage.swift](LauncherAndMenuBarPage.swift) | 1:1 还原主菜单栏浮窗、可打字命令面板（含 `sh` 终端速查）与全屏启动台 |
| [ClipboardAndShelfPage.swift](ClipboardAndShelfPage.swift) | 1:1 还原顶部剪贴板（含图片 OCR 联动）、刘海暂存区与独立文件处理窗口 |
| [ScheduleWidgetRecordingPage.swift](ScheduleWidgetRecordingPage.swift) | 1:1 还原日程待办、Mac 状态（含 AirPods 三端电量）、待办小组件、录屏胶片裁剪与网络抓包工作台 |
| [AppUninstallerPage.swift](AppUninstallerPage.swift) | 迭代中：废纸篓卸载残留检测弹窗（残留文件 + TCC 权限一键清理）与设置页配置 |
| [QuickLookPreviewPage.swift](QuickLookPreviewPage.swift) | 1:1 还原 QuickLook 格式化文档离线渲染（预览/源码切换）与文件夹占用大小双视窗预览 |

[返回源码目录](../README.md)
