# MenuBarOrganizer · Shared（上游共享代码）

Thaw 2.0.1 主应用与 XPC 服务共用的桥接、协议和工具源码；随引擎 vendored，不属于 OneBoard 自有分层。

- [Bridging/](Bridging/README.md) — 私有 CGS/SkyLight 符号声明与窗口截图桥接。
- [Services/](Services/README.md) — 主应用与 XPC 共用的请求/响应协议和服务名。
- [Utilities/](Utilities/README.md) — AX 帮助、诊断日志、窗口信息、负缓存策略等工具。

共享代码只依赖系统框架；OneBoard 的宿主适配在 `MenuBarOrganizerHost` 与 `OneBoardThawRuntime`，不放在这里。

[返回引擎](../README.md) · [工程结构](../../../../README.md)
