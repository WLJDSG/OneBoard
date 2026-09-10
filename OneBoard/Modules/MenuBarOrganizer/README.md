# MenuBarOrganizer · 菜单栏管理

负责菜单栏引擎的宿主接入、启停、状态项连接和设置桥接。

## 阅读入口

- [MenuBarOrganizerHost.swift](MenuBarOrganizerHost.swift)
- [ONEBOARD-INTEGRATION.md](Engine/ONEBOARD-INTEGRATION.md)

## 代码归属

Engine 保存完整引擎、资源与 XPC 工程，由 Xcode 独立构建；SwiftPM 排除它以免重复编译。状态项仍由 App_minimal 创建。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[菜单栏与状态面板](../../../docs/工程约束/菜单栏与状态面板.md)。
