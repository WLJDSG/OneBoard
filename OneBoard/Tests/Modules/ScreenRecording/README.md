# Tests · Modules · ScreenRecording

覆盖 `ScreenRecording` 模块的录屏状态、配置默认值、录制计时格式化与屏幕标注存储逻辑。

## 文件

- [ScreenRecordingTests.swift](ScreenRecordingTests.swift) — 录屏状态枚举、耗时格式化、`ScreenRecordingConfig` 默认值与 `RecordingAnnotationStore` 标注交互测试。
- [RecordingPostProcessTests.swift](RecordingPostProcessTests.swift) — 无损裁剪区间校验、GIF 导出参数钳制与按键回显格式化及连续重复折叠测试。
- [VideoTrimTrackGeometryTests.swift](VideoTrimTrackGeometryTests.swift) — 胶片裁剪时间轴坐标换算、起止手柄命中判定与最小间隔边界测试。

[返回 Modules](../README.md) · [返回 Tests](../../README.md)
