# Screenshot · 截图、标注与翻译

负责分屏截图、窗口选区、标注、手动长截图、OCR、贴图和翻译窗口。

## 阅读入口

- [ScreenshotViewModel.swift](ViewModels/ScreenshotViewModel.swift)
- [ScreenshotCaptureService.swift](Services/ScreenshotCaptureService.swift)

## 代码归属

截图会话统一结束与清理；翻译复用 AIModels 和 CodexAccounts 的配置，独立翻译窗口不依附新截图会话。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[截图与标注](../../../docs/工程约束/截图与标注.md)。
# 运行隔离

框选、标注和截图快捷键运行在 `--interaction-runtime screenshot` 独立进程中，复用签名主程序和原有截图逻辑；不启动抓包、剪贴板监控或账号扫描。AppKit 窗口保留在该进程自己的主线程，避免宿主其他功能的 UI 工作阻塞截图。

`QuickLaunchBindings` 仍负责快捷键注册，宿主先释放截图键，再由截图进程注册；改绑后释放旧键并通知宿主重试其他工具的绑定。主菜单通过管道请求截图，外观与配置同步，宿主退出时关闭截图进程及其窗口。权限沿用当前应用身份，真实屏幕录制与快捷键响应需桌面验收。
