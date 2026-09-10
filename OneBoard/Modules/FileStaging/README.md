# FileStaging · 文件暂存

检测文件拖动，控制顶部暂存区，接收、展示、拖出和分享文件。

## 阅读入口

- [DragDetector.swift](Services/DragDetector.swift)
- [NotchShelfView.swift](Views/NotchShelfView.swift)

## 代码归属

文件会话检测与投放后的文件读取分开；Finder 新建请求由 Shared 与扩展协作处理。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[文件与待办](../../../docs/工程约束/文件与待办.md)。
