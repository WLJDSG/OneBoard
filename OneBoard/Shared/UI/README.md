# Shared · UI

提供跨模块复用的设置页骨架、授权行、排序列表与厂商图标。

[AccountSettingsPageTemplate.swift](AccountSettingsPageTemplate.swift) 统一账号页布局并承载 `AccountAuthBannerState`；[AuthorizationRow.swift](AuthorizationRow.swift) 展示权限/目录的用途、状态与操作；[SettingsReorderList.swift](SettingsReorderList.swift) 支持拖拽排序且只在投放成功时提交；[AIVendorBrandIcon.swift](AIVendorBrandIcon.swift) 按供应商绘制矢量图标，Antigravity/WorkBuddy 优先读取本机 App 图标。通用视觉令牌仍在 Core/Theme。

组件只接收数据与回调；新增通用行或列表前先确认 Theme 与这里没有同类实现。

[返回 Shared](../README.md) · [工程结构](../../README.md)
