# Tests · 回归测试

保存宿主 SwiftPM 回归测试。

## 阅读入口

从与修改功能同名的 `*Tests.swift` 开始；运行命令为 `swift test --disable-sandbox`（在 OneBoard 目录执行）。

## 归属边界

按功能或回归场景命名测试；引擎自己的测试保留在 Engine。真实窗口、权限和鼠标交互测试需要 macOS 图形会话，构建通过不能代替桌面验收。

[返回工程结构](../README.md)
