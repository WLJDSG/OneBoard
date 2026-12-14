# OneBoard.App

OneBoard Windows 客户端 WPF 宿主主程序（`.NET 10 LTS` + `WPF-UI` + `H.NotifyIcon.Wpf`）。

## 文件与子目录

- `OneBoard.App.csproj`：WPF 宿主工程配置（支持 `win-x64` / `win-arm64`）。
- `app.manifest`：强制声明 `PerMonitorV2` DPI 感知与 Windows 10/11 兼容性。
- `App.xaml` / `App.xaml.cs`：宿主入口、单实例锁、全局热键、系统托盘菜单与关闭即销毁 UI 树的浮窗调度。
- `Services/`：宿主微内核组装根（`HostBootstrap`）、全局热键、自动更新检查、单实例锁、DPI 工具与冷启动内存采样。
- `Modules/`：Phase 3 六大高频刚需插件核心业务模块（`Clipboard`、`Launcher`、`Screenshot`、`FileStaging`、`TextTools`、`AiHub`）。
- `Views/`：居中命令面板、剪贴板历史、多屏透明截图浮窗、文件暂存磁吸抽屉、文本工具箱与 AI Hub 控制台窗口。
