# Clipboard · 剪贴板

监听剪贴板，保存历史、收藏与模板，提供预览、搜索及向原目标粘贴。

## 阅读入口

- [PasteboardMonitor.swift](Services/PasteboardMonitor.swift)
- [ClipboardPasteCoordinator.swift](ViewModels/ClipboardPasteCoordinator.swift)

## 代码归属

历史与模板使用各自存储；文件预览、缩略图与粘贴目标恢复不能放入列表绘制路径。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[文件与待办](../../../docs/工程约束/文件与待办.md)。
