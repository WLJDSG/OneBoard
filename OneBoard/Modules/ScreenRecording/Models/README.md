# ScreenRecording · Models

定义录屏配置、状态机以及录制期间的标注和点击波纹数据，不含采集与窗口逻辑。

- [ScreenRecordingModels.swift](ScreenRecordingModels.swift) — `ScreenRecordingConfig` 保存区域、显示器、系统声音、麦克风与帧率；`ScreenRecordingState` 表达选择、准备、录制和收尾阶段。
- [ScreenRecordingAnnotationModels.swift](ScreenRecordingAnnotationModels.swift) — 画笔、箭头、矩形、文字标注项与点击波纹，以及 `RecordingAnnotationStore` 的绘制开关和待提交文字状态。

[返回 ScreenRecording](../README.md) · [工程结构](../../README.md)
