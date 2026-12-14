# OneBoard.Runtime/EventBus

宿主统一领域事件总线模块。

## 文件

- `DomainEventBus.cs`：定义跨平台对齐的 `DomainEventKind` 与线程安全可释放订阅句柄，防止窗口销毁后委托泄漏。
