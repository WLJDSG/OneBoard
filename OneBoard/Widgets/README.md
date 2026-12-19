# Widgets · 小组件扩展

实现 WidgetKit 扩展，在桌面展示设备电量、供应商额度与日程。

- [OneBoardWidgetBundle.swift](OneBoardWidgetBundle.swift) 声明三个小组件及 30 分钟兜底时间线。电量与额度从 App Group 串行读取最新快照，示例数据只用于预览和占位。日程支持跨日展示与提交待办勾选操作。
- [DesktopWidgetViews.swift](DesktopWidgetViews.swift) 与样板间共用电量和额度视图。小号两列、中号四列，大号按两列展示，超过四台切为四列，最多八台。AirPods 单环区分双耳和仓电量，额度按账号和周期展示，大号附剩余进度条。
- [Info.plist](Info.plist) 注册 `com.apple.widgetkit-extension` 扩展点与 `com.oneboard.mac.widgets` 标识。
- [OneBoardWidgets.entitlements](OneBoardWidgets.entitlements) 开启 App Sandbox 与 App Group。

扩展运行在沙盒内，不访问主应用数据库或网络。

[返回工程结构](../README.md)
