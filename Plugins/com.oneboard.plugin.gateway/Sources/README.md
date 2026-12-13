# Sources · 网关插件源码

- [GatewayPluginEntry.swift](GatewayPluginEntry.swift)：实现 `OneBoardNativePluginEntryPoint`，托管网关切换浮窗、设置页插槽与宿主动作分发。
- [GatewayProfile.swift](GatewayProfile.swift) / [NetworkSnapshot.swift](NetworkSnapshot.swift)：网关方案与当前网络状态快照模型。
- [GatewayService.swift](GatewayService.swift) / [GatewaySwitcher.swift](GatewaySwitcher.swift) / [OneBoardGatewayHelper.swift](OneBoardGatewayHelper.swift) / [NetworkInspector.swift](NetworkInspector.swift) / [GatewayCommandRunner.swift](GatewayCommandRunner.swift) / [GatewayRouteParser.swift](GatewayRouteParser.swift) / [GatewayShellQuoting.swift](GatewayShellQuoting.swift) / [GatewayProfileStore.swift](GatewayProfileStore.swift)：网络探测、方案持久化与白名单受控 Helper 管理。
- [GatewayViewModel.swift](GatewayViewModel.swift) / [GatewayProfileEditorViewModel.swift](GatewayProfileEditorViewModel.swift)：状态协调与表单校验。
- [GatewaySettingsView.swift](GatewaySettingsView.swift) / [GatewayProfileEditorView.swift](GatewayProfileEditorView.swift) / [GatewaySwitcherPanelView.swift](GatewaySwitcherPanelView.swift)：设置页、方案编辑器与快速切换浮窗视图。
