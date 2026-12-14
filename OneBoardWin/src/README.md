# OneBoardWin/src

OneBoard Windows 客户端主程序、紧凑设计体系、统一数据层、插件运行时、插件 SDK 与原生桥接库源码目录。

## 子目录

- `OneBoard.App/`：WPF 托盘宿主、单实例锁、全局热键、自动更新、Per-Monitor V2 浮窗及六大高频刚需插件 MVP。
- `OneBoard.DesignSystem/`：WPF-UI 紧凑主题 Token、全局隐藏滚动条样式与支持 Win11 圆角的无边框磨砂浮窗基类。
- `OneBoard.PluginSDK/`：v2 插件清单模型、前向兼容权限解析、清单校验器、权限守卫与 `IOneBoardPlugin` 契约。
- `OneBoard.NativeBridge/`：对 `CoreRust/crates/oneboard-ffi` 的 C# P/Invoke 封装与安全内存释放客户端。
- `OneBoard.Data/`：统一 SQLite WAL 单写队列、幂等迁移、FTS5 增量全文检索与 256KB+ 内容寻址 `BlobStorage`。
- `OneBoard.Runtime/`：宿主总控 `ResourceManager`（6 大子系统）、三级按需插件运行时、`DomainEventBus`、命名管道与共享内存零拷贝通道。
