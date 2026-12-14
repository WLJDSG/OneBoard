# OneBoard.Runtime

OneBoard Windows 宿主运行时：统一资源与功耗总控、三级按需插件生命周期、领域事件总线与进程间通信通道。

## 文件与子目录

- `OneBoard.Runtime.csproj`：`.NET 10` 类库工程配置（启用 `AllowUnsafeBlocks`）。
- `Resources/`：`ResourceManager` 及其 6 大子系统（CPU、内存水位、有界队列、引擎子进程、有界缓存、电池/锁屏功耗降级）。
- `Plugins/`：`TieredPluginRuntime` 三级按需加载运行时。
- `EventBus/`：`DomainEventBus` 跨模块领域事件总线。
- `Ipc/`：命名管道 JSON-RPC 通道与共享内存零拷贝租约句柄。
