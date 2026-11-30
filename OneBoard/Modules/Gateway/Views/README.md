# Gateway · Views

网关设置页、方案编辑表单与菜单栏快速切换面板。

目录三个文件：[GatewaySettingsView.swift](GatewaySettingsView.swift) 展示当前网络卡片、方案列表与 Helper 状态，并触发切换、刷新和安装；[GatewayProfileEditorView.swift](GatewayProfileEditorView.swift) 编辑方案标题、模式、网关、DNS、图标与说明；[GatewaySwitcherPanelView.swift](GatewaySwitcherPanelView.swift) 是菜单栏弹出面板，按方案数量计算尺寸并显示当前网络摘要。
面板关闭走 `MenuBarManager.closeGatewaySwitcherPanel()`。

[返回 Gateway](../README.md) · [工程结构](../../README.md)
