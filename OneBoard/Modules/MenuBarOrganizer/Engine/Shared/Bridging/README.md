# Shared · Bridging

以 `@_silgen_name` 与动态加载暴露 macOS 私有窗口服务器接口，供引擎读取窗口、空间和截图。

- [Shims.swift](Shims.swift) — CGSConnection/Display/Event/Space/Window 符号声明、`CGSSpaceMask` 及 SkyLight 函数类型。
- [Bridging.swift](Bridging.swift) — `Bridging` 命名空间：连接属性、显示器与空间查询、窗口列表/层级，以及 SkyLight 与 ScreenCaptureKit 截图。

调用方应使用 `Bridging` 的封装方法而非直接调用 shim；私有 API 行为随 macOS 版本变化。

[返回 Shared](../README.md) · [工程结构](../../../../../README.md)
