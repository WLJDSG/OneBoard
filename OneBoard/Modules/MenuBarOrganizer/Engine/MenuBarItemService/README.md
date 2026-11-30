# MenuBarOrganizer · MenuBarItemService（上游 XPC）

Thaw 2.0.1 的 XPC 服务源码，在独立进程中完成菜单栏项源进程识别；随引擎 vendored，不是 OneBoard 自有分层。

- [main.swift](main.swift) — 设置 AX 消息超时，启动 SourcePIDCache 与 XPC Listener，并维持带自动释放池的 RunLoop。
- [Listener.swift](Listener.swift) — 处理 start、configureLogging、sourcePIDs 请求，并限制日志文件只能位于应用日志目录。
- [SourcePIDCache.swift](SourcePIDCache.swift) — 用 Accessibility 与 CGWindow 扫描并缓存菜单栏项的来源 PID。
- [ExtrasMenuBarProbeStore.swift](ExtrasMenuBarProbeStore.swift) — 在服务自身 defaults 域保存 extras 菜单栏探测记忆。
- [Resources/](Resources/README.md) — XPC 服务的 Info.plist。

服务名等集成边界在 Shared/Services 中由 OneBoard 调整；扫描、缓存与协议主体保留上游实现。

[返回引擎](../README.md) · [工程结构](../../../../README.md)
