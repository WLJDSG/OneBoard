# LocalIntelligence · 本地与云端可切换智能分析

统一智能分析后端路由、全系 Apple Silicon 硬件内存分级、电脑空闲自动分析调度器、屏幕记忆本地嵌入引擎与设置界面。

编译为独立 SwiftPM target `OneBoardLocalIntelligence`，是本仓唯一链接 MLX / Tokenizers 的业务库；`OneBoardKit` 已彻底移除这些依赖。宿主能力（屏幕记忆存储、空闲调度、应用索引、网页归档）经 [Services/LocalIntelligenceHostBridge.swift](Services/LocalIntelligenceHostBridge.swift) 以闭包注入，由 `App/OneBoardModuleHooksBootstrap.swift` 装配。

## 目录

- [Services/](Services/README.md) — 本地/云端可切换推理路由、本地嵌入引擎与电脑空闲自动分析调度器。
- [Views/](Views/README.md) — 「设置 → 本地知识库」原生配置视图，随本 target 编译。

[返回功能模块](../README.md)
