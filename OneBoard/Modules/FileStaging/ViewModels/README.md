# FileStaging · ViewModels

暂存区显示、文件增删与分享的交互状态。

目录仅一个文件：[FileStagingViewModel.swift](FileStagingViewModel.swift) — 管理暂存列表、刘海架展开/收起与悬浮窗显示，按屏幕计算 notch 安全区与触发热区；处理文件添加（书签与缩略图）、删除、AirDrop 分享及分享回调，并驱动 `NotchShelfView` 的展示状态。
刘海面板重写 `constrainFrameRect`，允许贴到物理屏幕顶边。

[返回 FileStaging](../README.md) · [工程结构](../../README.md)
