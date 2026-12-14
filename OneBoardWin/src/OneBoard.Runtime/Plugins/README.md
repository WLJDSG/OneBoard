# OneBoard.Runtime/Plugins

务实三级按需插件运行时模块。

## 文件

- `TieredPluginRuntime.cs`：启动阶段仅扫描 `manifest.json` 零动态库加载，管理 `hot` / `lazy` / `isolatedProcess` 生命周期状态迁移并强制执行权限隔离红线。
