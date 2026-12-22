# Shared · Widgets

定义小组件共享快照并写入 App Group 容器。

- [WidgetSharedSnapshot.swift](WidgetSharedSnapshot.swift) 定义宿主和扩展共用的组件标识、快照模型、日程跨日逻辑与 `WidgetSnapshotStore`。App Group 为 `2P7R7KYFWG.com.oneboard.mac.widgets`，非沙盒时回退到 Group Containers 路径。
- [WidgetSnapshotPublisher.swift](WidgetSnapshotPublisher.swift) 在宿主检查旧扩展后合并读取启动快照。按 WidgetKit 配置筛选类型，首次配置为空时复查一次，查询失败时兼容按内容补刷。电量和额度分别按 20 分钟节流，日程合并 2 秒内的连续编辑，到期重读最终快照。相同展示内容不重复请求刷新。

快照只含展示字段，不写入密钥、完整响应或用户正文。

[返回 Shared](../README.md) · [工程结构](../../README.md)
