# 样板间分页面源码

按 OneBoard 真实窗口形态组织的模块化高保真页面；改版时在对应文件中增量更新并标记迭代状态，上线后统一收敛回「已上线」基线。

| 文件 | 覆盖窗口与模块 |
| --- | --- |
| [SettingsWorkspace.swift](SettingsWorkspace.swift) | 迭代中的设置中心、侧栏搜索与整理、剪贴板单页和现有设置页导航 |
| [ToolAccessPage.swift](ToolAccessPage.swift) | 「授权」下 AI 工具访问的配对、授权、逐次确认、连接管理与演示操作 |
| [ToolAccessPreview.swift](ToolAccessPreview.swift) | 仅驻留在样板间的请求、工具和连接状态，处理到期、拒绝与撤销 |
| [ToolAccessExamples.swift](ToolAccessExamples.swift) | AI 工具访问的渲染场景和可重复执行的交互检查 |
| [MenuWorkspace.swift](MenuWorkspace.swift) | 迭代中的快捷面板、菜单栏布局编辑器、跨区排序与状态图标设置与会话数据 |
| [SettingsWindowPages.swift](SettingsWindowPages.swift) | 1:1 还原 4 大分组 14 个设置页（含「启动与交互」「通用」、本地知识库、数据与备份及实体键盘快捷键页及绑定窗口预览） |
| [AppearanceThemePrototypePage.swift](AppearanceThemePrototypePage.swift) | 1:1 还原「外观与主题」设置页、主题预设与样式微调、插件声明式设置页示例 |
| [ContextMenuSettingsPage.swift](ContextMenuSettingsPage.swift) | 「文件与访达」双分页与废纸篓场景，以及已上线设置页（访达操作与 OneBoard 操作共用预览、隐藏文件与选区可见性、新建文件类型、文件暂存区与卸载残留清理） |
| [LocalKnowledgeBasePage.swift](LocalKnowledgeBasePage.swift) | 1:1 还原「回想 / 个人知识库 / 文件与范围」三标签窗口与本机问答/知识库详情布局 |
| [TextToolsWorkbenchPage.swift](TextToolsWorkbenchPage.swift) | 1:1 还原开发工具箱（3 分类手风琴侧栏及离线本地开发工具交互） |
| [LauncherAndMenuBarPage.swift](LauncherAndMenuBarPage.swift) | 1:1 还原主菜单栏浮窗、可打字命令面板（含 `sh` 终端速查）与全屏启动台的网格、列表、分区搜索、二级选模和 AI 排版全量归组预览 |
| [FileToolPanels.swift](../../../../Plugins/com.oneboard.plugin.file-processing/Sources/FileToolPanels.swift) | 文件处理的压缩、解压、预览、重命名及裁剪面板和文件图标 |
| [ClipboardAndShelfPage.swift](ClipboardAndShelfPage.swift) | 顶部剪贴板（含图片 OCR 联动）、刘海暂存区、操作指南录制与停止编辑预览、独立文件处理窗口与访达压缩、解压菜单 |
| [DesktopWidgetsPage.swift](DesktopWidgetsPage.swift) | 复用正式桌面组件视图，展示账号分组、周期额度、固定列设备电量和 AirPods 双耳与仓电量 |
| [ScheduleWidgetRecordingPage.swift](ScheduleWidgetRecordingPage.swift) | 日程待办、7 天天气、多地点切换、自动定位与手动选城、逐小时详情预览、Mac 状态（含 AirPods 三端电量）、待办小组件、录屏胶片裁剪与网络抓包工作台 |
| [AppUninstallerPage.swift](AppUninstallerPage.swift) | 独立应用管理、容量分布、关联文件与隐私授权、废纸篓监听弹窗和设置 |
| [QuickLookPreviewPage.swift](QuickLookPreviewPage.swift) | 1:1 还原 QuickLook 格式化文档离线渲染（预览/源码切换）与文件夹占用大小双视窗预览 |
| [RemoteDesktopPage.swift](RemoteDesktopPage.swift) | 远程桌面设备首页及场景切换，含手机、横屏、平板、Mac、配对、输入及跨网演示，展示移动端操作设置和画质选项 |
| [RemoteNetworkPage.swift](RemoteNetworkPage.swift) | 模拟局域网发现、跨网直连、iCloud 邀请、个人 Cloudflare 授权、自动中继和用量保护 |
| [RemoteControls.swift](RemoteControls.swift) | 各端模拟会话和画质选项，手机、平板的触控板、快捷键、演示、输入和暂存状态 |
| [RemoteCanvasView.swift](RemoteCanvasView.swift) | 模拟远端文稿，支持直接点按、长按拖动、双指缩放和放大后平移，与触控板共享指针位置 |
| [RemoteDeviceCenter.swift](RemoteDeviceCenter.swift) | Mac 设备首页、首次授权、共享状态、设备权限、外出自检与精简设置的交互原型 |
| [RemoteMacWindow.swift](RemoteMacWindow.swift) | Mac 主控窗口和全屏菜单中的画质切换，局部 AppKit 鼠标、触控板、键盘事件 |
| [RemotePairing.swift](RemotePairing.swift) | Mac 设备首页的短时邀请与附近设备入口，模拟 Mac 首次授权、手机及平板扫码或输码、系统选屏、首帧自动保存与可信重连，以及系统拒绝、历史设备、外出自检、到期断开和控制权交接 |

[返回源码目录](../README.md)
