# OneBoard.Runtime/Resources

宿主唯一资源与功耗调度总控模块。

## 文件

- `ResourceManager.cs`：整合 `CpuScheduler`、`MemoryManager`、`BoundedTaskScheduler`、`EngineProcessManager`（含 Windows `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` 防僵尸机制）、`BoundedCacheManager`（拒绝 >256 KB 大对象）与 `PowerManager` 六大子系统。
