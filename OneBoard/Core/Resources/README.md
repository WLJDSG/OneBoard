# Core · Resources

macOS 端统一资源管理底座，与 Windows 端 `OneBoard.Runtime.ResourceManager` 保持 6 大子系统语义一致。

## 文件

- [ResourceManager.swift](ResourceManager.swift) — 提供 CPU 后台并发上限（`CpuScheduler`）、内存压力分级与淘汰钩子（`MemoryManager`）、有界任务队列（`BoundedTaskScheduler`）、独立子进程空闲超时托管（`EngineProcessManager`）、严格 256 KB 单对象上限 LRU 缓存（`BoundedCacheManager`）以及低电量模式降频策略（`PowerManager`）。

[返回 Core](../README.md)
