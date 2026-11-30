# Shared · Services

定义主应用与 XPC 服务之间的 Codable 请求/响应契约。

[MenuBarItemService.swift](MenuBarItemService.swift) 声明 `start`、`configureLogging(filePath:)`、`sourcePIDs([WindowInfo])` 三种请求及对应响应，并保存 XPC 服务名；OneBoard 集成时把服务名改为 `com.oneboard.mac.MenuBarItemService`，消息结构保持上游设计。

文件只包含协议定义，由 Listener 与主应用连接层共同引用。

[返回 Shared](../README.md) · [工程结构](../../../../../README.md)
