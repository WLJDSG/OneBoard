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
