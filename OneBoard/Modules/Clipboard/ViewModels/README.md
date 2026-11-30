# Clipboard · ViewModels

协调列表状态、回贴目标与粘贴流程，把界面操作转成仓库调用和原应用恢复。

## 文件

[ClipboardListViewModel.swift](ClipboardListViewModel.swift) 管理加载、搜索、收藏过滤与选中项并监听剪贴板通知；[ClipboardLocalPasteTarget.swift](ClipboardLocalPasteTarget.swift) 记录应用内 NSTextView 的光标位置以便回贴；[ClipboardPasteCoordinator.swift](ClipboardPasteCoordinator.swift) 写入剪贴板、关闭浮窗、定位原应用并执行粘贴。

[返回 Clipboard](../README.md) · [工程结构](../../../README.md)
