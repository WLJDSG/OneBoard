# Shared · WindowManagement

创建并维护浮窗与悬停卡片。

[FloatingWindowManager.swift](FloatingWindowManager.swift) 生成可复用的置顶 `NSPanel`，支持跨 Space、非激活显示与缩放；[HoverCardController.swift](HoverCardController.swift) 管理悬停延迟、固定、编辑态与移出关闭。业务内容由调用方以视图注入，这里只处理窗口层级和显示生命周期。

新增面板先复用这里的层级与显示策略，功能内容与状态留在所属模块。

[返回 Shared](../README.md) · [工程结构](../../README.md)
