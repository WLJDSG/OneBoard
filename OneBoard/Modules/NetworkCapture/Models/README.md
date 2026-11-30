# NetworkCapture · Models

定义抓包工作台共享的流量、会话、规则与完整会话包；只放数据结构和派生展示值，不接触引擎或数据库。

- [CaptureModels.swift](CaptureModels.swift) — `CaptureHeader`、`CaptureFlow`、`CaptureSession`、`CaptureRule` 与 `CaptureFailure`；提供 Host、路径、状态标签、JSON 判断、正文文本和可重放性等派生属性。
- [CaptureSessionPackage.swift](CaptureSessionPackage.swift) — 完整会话包的编解码：用 `schemaVersion` 和 SHA-256 摘要封装 flows、rules 与 streams，供导出和导入校验。

[返回 NetworkCapture](../README.md) · [工程结构](../../README.md)
