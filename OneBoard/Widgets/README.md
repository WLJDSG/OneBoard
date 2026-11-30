# Widgets · 小组件扩展

实现 WidgetKit 扩展，在桌面展示设备电量与 AI 额度快照。

[OneBoardWidgetBundle.swift](OneBoardWidgetBundle.swift) 声明 `@main` WidgetBundle、电量与额度两个小组件及 30 分钟兜底时间线，快照缺失时使用示例数据；[Info.plist](Info.plist) 注册 `com.apple.widgetkit-extension` 扩展点与 `com.oneboard.mac.widgets` 标识；[OneBoardWidgets.entitlements](OneBoardWidgets.entitlements) 开启 App Sandbox 与 App Group。数据采集和写盘在主应用的 Shared/Widgets，这里只读快照；主应用按内容变化请求重载，兜底时间线只负责在请求被系统延迟时重新读取最新文件。

扩展运行在沙盒内，不访问主应用数据库或网络。

[返回工程结构](../README.md)
