# OneBoard.App/Services

Windows 宿主基础设施服务目录。

## 文件

- `HostBootstrap.cs`：宿主组装根，初始化 `ResourceManager`、SQLite WAL/FTS5、`BlobStorage`、`TieredPluginRuntime` 与六大高频插件服务。
- `GlobalHotkeyService.cs`：基于 Win32 `RegisterHotKey` / `WM_HOTKEY` 的零轮询全局热键服务。
- `AutoUpdateService.cs`：基于 `WLJDSG/OneBoard-Releases` `releases-windows.json` 的架构匹配与 SemVer 更新检查。
- `SingleInstanceGuard.cs`：命名互斥锁单实例守卫。
- `NativeDpiHelper.cs`：Per-Monitor V2 DPI 与显示器物理像素查询辅助。
- `StartupMetricsSampler.cs`：冷启动耗时、`PrivateMemorySize64` 与 `WorkingSet64` 基线采样器。
