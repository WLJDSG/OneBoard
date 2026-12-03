# ScreenRecording · Services

用 ScreenCaptureKit 采集选区画面与音频，交给 AVAssetWriter 写成 H.264 MP4，并维护可暂停的录制时间轴。

- [ScreenRecordingEngine.swift](ScreenRecordingEngine.swift) — 建立 SCStream/SCContentFilter、按显示器缩放换算像素尺寸，混入系统声音和可选麦克风；负责写盘、暂停/继续、停止后生成缩略图并写入截图历史、弹出预览。
- [RecordingPostProcessService.swift](RecordingPostProcessService.swift) — 提供 AVFoundation Passthrough 无损裁剪、纯原生 ImageIO 抽帧导出 GIF（零 `ffmpeg` 依赖）以及复用 `SecureInputMonitor` 自动隐私屏蔽的录制期按需按键回显服务。

输出到桌面 `OneBoard 录屏 yyyy-MM-dd HH.mm.ss.mp4`；开始与停止只由 `ScreenRecordingOverlayController` 触发，错误通过 `lastError` 与提示框返回。

[返回 ScreenRecording](../README.md) · [工程结构](../../README.md)
