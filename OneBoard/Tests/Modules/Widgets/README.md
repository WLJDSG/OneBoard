# Tests · Widgets

小组件数据快照回归：电池与额度快照的 Codable 往返、内容签名与 WidgetKit 重载节流。

## 文件
- [WidgetSnapshotTests.swift](WidgetSnapshotTests.swift) — 电池设备/运行时长与额度快照编码解码后字段保持；时间戳变化不触发重载，可见内容变化才更新签名；重载窗口按 20 分钟节流。

[返回 Tests](../../README.md)
