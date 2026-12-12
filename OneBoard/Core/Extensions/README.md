# Core · Extensions

补足 Foundation 与 AppKit 类型的通用格式化、编码和缩放能力。

[Date+Extensions.swift](Date+Extensions.swift) 提供 `timeAgoDescription`（如“2 分钟前”）、`shortTimeString` 与 `shortDateString`；[NSImage+Extensions.swift](NSImage+Extensions.swift) 提供保留色彩空间的 `pngData`、`jpegData` 压缩，以及 `resized(to:)`、`resized(maxSize:)`；[NotificationName+OneBoard.swift](NotificationName+OneBoard.swift) 定义宿主与独立 Target 共用的权限流程、系统能力状态通知名。这里只放无业务状态、可被多个模块直接调用的扩展，界面专用样式归 Theme。

新增扩展前先确认 Foundation/AppKit 没有等价 API，并保持不依赖业务类型。

[返回 Core](../README.md) · [工程结构](../../README.md)
