# ScreenRecording · Views

录屏的选区遮罩、窗口吸附、悬浮控制条和录制标注画布，全部以置顶 NSPanel 实现。

- [ScreenRecordingOverlayWindow.swift](ScreenRecordingOverlayWindow.swift) — `ScreenRecordingOverlayController` 管理选区面板生命周期、录制启停与点击波纹监听。
- [ScreenRecordingSelectionView.swift](ScreenRecordingSelectionView.swift) — 选区框选与八向调整视图、录制标注画布与点击波纹视图。
- [ScreenRecordingControlBarView.swift](ScreenRecordingControlBarView.swift) — 录制悬浮控制条（主 HUD、标注工具条与帧率切换）。
- [VideoTrimTrackView.swift](VideoTrimTrackView.swift) — 录屏预览里的胶片时间轴：缩略图条、可拖拽起止手柄，拖动时回调目标秒数做实时画面预览。

控制条只把自己排除在采集之外，遮罩、标注和点击效果会真实写进视频；停止后恢复普通鼠标事件并清理监听器。

[返回 ScreenRecording](../README.md) · [工程结构](../../README.md)
