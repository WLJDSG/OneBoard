# Shared · Services

提供跨模块复用的桌面应用生命周期控制。

[DesktopApplicationLifecycleController.swift](DesktopApplicationLifecycleController.swift) 定义关闭、等待进程退出和重新启动的协议与系统实现，供账号切换后重启目标客户端，并用 L10n 包装失败提示。它只操作进程生命周期，不读写账号配置或业务数据。

关闭先请求退出，2 秒后补 SIGTERM，超过总等待时间则报错，避免重启命中旧实例。

[返回 Shared](../README.md) · [工程结构](../../README.md)
