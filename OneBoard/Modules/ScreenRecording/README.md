# ScreenRecording · 屏幕录制

框选屏幕区域或吸附窗口后录制画面，可选系统声音与麦克风；支持暂停、继续、录制中画笔标注和点击波纹，结束后输出 H.264 MP4。

## 阅读入口

- [ScreenRecordingEngine.swift](Services/ScreenRecordingEngine.swift)
- [ScreenRecordingOverlayWindow.swift](Views/ScreenRecordingOverlayWindow.swift)
- [ScreenRecordingModels.swift](Models/ScreenRecordingModels.swift)

## 代码归属

- `Models/`：录制配置、状态机、标注与点击波纹模型。
- `Services/`：ScreenCaptureKit 采集、音视频写入及暂停时间轴。
- `Views/`：选区遮罩、窗口候选、悬浮控制条与录制标注画布。

录制文件先写到桌面，结束后的缩略图、历史记录和预览复用 Screenshot 模块的 `ScreenshotHistoryStore` 与 `RecordingPreviewWindowManager`；权限不足时只提示，不降级录屏。

[返回模块导航](../README.md) · [工程结构](../../README.md)
