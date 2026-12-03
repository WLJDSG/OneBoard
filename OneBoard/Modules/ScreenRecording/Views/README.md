# ScreenRecording · Views

录屏的选区遮罩、窗口吸附、悬浮控制条和录制标注画布，全部以置顶 NSPanel 实现。

- [ScreenRecordingOverlayWindow.swift](ScreenRecordingOverlayWindow.swift) — `ScreenRecordingOverlayController` 管理选区与八向调整手柄、可见窗口候选、开始/停止控制条及 Esc/点击监听；内嵌画布在录制中绘制标注和点击波纹。
- [VideoTrimTrackView.swift](VideoTrimTrackView.swift) — 录屏预览里的胶片时间轴：缩略图条、可拖拽起止手柄，拖动时回调目标秒数做实时画面预览。

控制条只把自己排除在采集之外，遮罩、标注和点击效果会真实写进视频；停止后恢复普通鼠标事件并清理监听器。

[返回 ScreenRecording](../README.md) · [工程结构](../../README.md)
