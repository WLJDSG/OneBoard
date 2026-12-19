# Shared · Widgets

定义小组件共享快照并写入 App Group 容器。

[WidgetSharedSnapshot.swift](WidgetSharedSnapshot.swift) 定义电量、额度与日程的 Codable 结构和跨日展示逻辑，以及 `WidgetSnapshotStore`（App Group `2P7R7KYFWG.com.oneboard.mac.widgets`，非沙盒时回退到 Group Containers 路径）；[WidgetSnapshotPublisher.swift](WidgetSnapshotPublisher.swift) 合并插件快照读取请求，在启动、激活与唤醒时重新读取共享快照。每次轮询都更新快照；仅当小组件绘制内容变化时请求 WidgetKit 重载，并按 20 分钟节流，避免高频请求耗尽系统每日刷新预算。展示界面在 OneBoard/Widgets。

快照只含展示字段，不写入密钥、完整响应或用户正文。

[返回 Shared](../README.md) · [工程结构](../../README.md)
