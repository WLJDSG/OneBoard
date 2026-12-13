# Sources

Mac 状态插件源码：

- `SystemStatusPluginEntry.swift` — 原生插件入口、菜单栏 `NSStatusItem` 与浮窗自托管。
- `SystemStatusPluginSupport.swift` — 插件侧本地化、样式、进程执行器与 Widget 快照兼容垫片。
- `MacStatusModel.swift`、`MacStatusView.swift`、`MacStatusSettingsView.swift`、`MacStatusAppUsageSampler.swift` — 系统指标采集与面板视图。
- `DeviceBatteryModels.swift`、`DeviceBatteryCollectors.swift`、`DeviceBatteryMonitor.swift` — 多设备电量采集与低电提醒。
- `PortInspectorService.swift` — 端口与进程急救箱服务。

[返回插件目录](../README.md)