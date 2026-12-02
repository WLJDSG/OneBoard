# Shared · MenuBar

管理菜单栏状态项、主菜单浮窗和层级子菜单。

[MenuBarManager.swift](MenuBarManager.swift) 持有主、日历、Mac 状态项，创建剪贴板、网关与主菜单浮窗并维护全局鼠标监听；[MenuBarManager+StatusIcons.swift](MenuBarManager+StatusIcons.swift) 负责菜单栏主图标、日历与 Mac 状态指标的矢量绘制；[MainMenuPopoverView.swift](MainMenuPopoverView.swift) 是主图标点击后的快捷网格；[MenuBarSubmenuViews.swift](MenuBarSubmenuViews.swift) 提供新建文件、AI 模型、账号与维护子菜单；[MenuBarStartupRecovery.swift](MenuBarStartupRecovery.swift) 只修复本 Bundle 在 macOS 26 被错误关联的 `trackedApplications` 记录。各功能面板内容仍归对应 Modules。

状态项由程序入口预创建后传入；启动修复只处理已确认的错误记录，不猜测图标坐标。

[返回 Shared](../README.md) · [工程结构](../../README.md)
