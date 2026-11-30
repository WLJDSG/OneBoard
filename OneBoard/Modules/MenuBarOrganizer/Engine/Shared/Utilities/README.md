# Shared · Utilities

主应用与 XPC 服务共用的常量、AX 辅助、窗口描述、诊断日志和缓存策略。

- [AXHelpers.swift](AXHelpers.swift) — AX 信任检查、元素查找、extras 菜单栏与子元素属性读取。
- [CodeSigningInfo.swift](CodeSigningInfo.swift) — 读取当前进程 team identifier，供 XPC 同队校验判断。
- [DiagnosticLogger.swift](DiagnosticLogger.swift) — OSLog 与可选文件日志，接收引擎的 configureLogging 配置。
- [SharedConstants.swift](SharedConstants.swift) — 所有 target 共用的 SkyLight 路径键、AX 消息超时等常量。
- [SharedExtensions.swift](SharedExtensions.swift) — CGError/CGPoint/CGRect 的日志与几何扩展、队列辅助。
- [WindowInfo.swift](WindowInfo.swift) — 窗口 ID、owner PID、bounds、层级、标题和可见性描述。
- [SourcePIDNegativeCachePolicy.swift](SourcePIDNegativeCachePolicy.swift) — 源 PID 解析失败后的重试 TTL 阶梯。
- [ExtrasMenuBarNegativeCachePolicy.swift](ExtrasMenuBarNegativeCachePolicy.swift) — 无 extras 菜单栏应用的重试 TTL 阶梯。
- [ExtrasMenuBarProbeMemory.swift](ExtrasMenuBarProbeMemory.swift) — 跨会话记住无 extras 的应用，减少冷启动全量扫描。
- [MarkerPairResolver.swift](MarkerPairResolver.swift) — 按宽度把未解析图标与 bundle ID 标题的 marker 窗口配对。

[返回 Shared](../README.md) · [工程结构](../../../../../README.md)
