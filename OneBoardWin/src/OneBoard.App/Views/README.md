# OneBoard.App/Views

Windows 宿主与全部模块浮窗目录（全部继承 `AcrylicFloatingWindow` 或透明全屏浮窗，关闭即销毁 UI 树）。

## 文件

- `CommandPaletteWindow.xaml` / `.xaml.cs`：全局居中命令面板（`Alt+Space`）。
- `ClipboardHistoryWindow.xaml` / `.xaml.cs`：支持 FTS5 实时检索与双击回填的剪贴板历史浮窗（`Alt+V`）。
- `TransparentOverlayWindow.xaml` / `.xaml.cs`：Per-Monitor V2 多屏物理像素透明截图浮窗（`Alt+A`，支持拖拽框选、实时像素尺寸 HUD、GDI `BitBlt` 物理像素截屏回写剪贴板与 `BlobStorage` 落盘）。
- `FileStagingDrawerWindow.xaml` / `.xaml.cs`：屏幕左/右边缘磁吸文件暂存抽屉（支持 Explorer `FileDrop` 拖入拖出）。
- `TextToolsWindow.xaml` / `.xaml.cs`：基于 `CoreRust` 的文本格式化/压缩/隐私脱敏/Markdown 表格工具面板。
- `AiHubWindow.xaml` / `.xaml.cs`：本地推理端点与 `oneboard-proxy` 独立引擎按需启停面板。
- `NetworkCaptureWindow.xaml` / `.xaml.cs`：纯 Rust `oneboard-capture` 抓包控制台（启停、系统代理自动接管/恢复、CA 证书 DPAPI/卸载清理、流量明细）。
- `LocalIntelligenceWindow.xaml` / `.xaml.cs`：本地推理硬件探测（CUDA → Vulkan → CPU）、Ollama / LM Studio 自动发现、按需模型下载清单与屏幕记忆 FTS5 检索面板。
- `SystemStatusWindow.xaml` / `.xaml.cs`：Windows 系统状态监控浮窗（CPU、内存、电池/低电量模式与本地引擎状态；不含 Apple 多设备电量）。
- `TodoCalendarWindow.xaml` / `.xaml.cs`：纯本地 SQLite 待办与日程浮窗（不含 Apple 提醒事项/iCloud 同步）。
- `GatewayWindow.xaml` / `.xaml.cs`：Webhook 与本地 HTTP 网关通道管理浮窗。
- `ThemeStudioWindow.xaml` / `.xaml.cs`：主题工作台（实时切换 `Application.Current.Resources` Fluent 令牌）。
