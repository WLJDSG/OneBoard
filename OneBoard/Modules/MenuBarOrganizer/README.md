# MenuBarOrganizer · 菜单栏管理

负责菜单栏引擎的宿主接入、启停、状态项连接和设置桥接。设置页由紧凑实时预览和常驻、收起、永久隐藏三组图标组成；采用固定展开行为，图标自动换行。实时预览与整理区使用同一份完整顺序；启动清理保留 OneBoard 日历、Mac 状态和主图标的位置。间距确认使用非模态窗口，避免阻塞截图等异步操作。

## 阅读入口

- [MenuBarOrganizerHost.swift](MenuBarOrganizerHost.swift)
- [ONEBOARD-INTEGRATION.md](Engine/ONEBOARD-INTEGRATION.md)

## 代码归属

Engine 保存完整引擎、资源与 XPC 工程，由 Xcode 独立构建；SwiftPM 排除它以免重复编译。状态项仍由 App_minimal 创建。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[菜单栏与状态面板](../../../docs/工程约束/菜单栏与状态面板.md)。
