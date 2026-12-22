# Shared · MenuBar

管理菜单栏状态项、主菜单浮窗和层级子菜单。

[MenuBarManager.swift](MenuBarManager.swift) 持有主、日历、Mac 状态项并构建基础菜单；[MenuBarManager+Menus.swift](MenuBarManager+Menus.swift) 负责账号与 AI 模型子菜单及延迟卸载逻辑；[MenuBarManager+Panels.swift](MenuBarManager+Panels.swift) 负责网关、浮动剪贴板窗口与权限重置交互；[MenuBarManager+StatusIcons.swift](MenuBarManager+StatusIcons.swift) 负责菜单栏主图标、日历与 Mac 状态指标的矢量绘制；[MainMenuPopoverView.swift](MainMenuPopoverView.swift) 显示主菜单卡片与操作列表；[MenuPanelLayout.swift](MenuPanelLayout.swift) 管理菜单工具、分区排序、显隐与设置预览；[MenuBarSubmenuViews.swift](MenuBarSubmenuViews.swift) 提供新建文件、AI 模型、账号与维护子菜单；[MenuBarStartupRecovery.swift](MenuBarStartupRecovery.swift) 只修复本 Bundle 在 macOS 26 被错误关联的 `trackedApplications` 记录。各功能面板内容仍归对应 Modules。

状态项由程序入口预创建后传入；启动修复只处理已确认的错误记录，不猜测图标坐标。

[返回 Shared](../README.md) · [工程结构](../../README.md)
