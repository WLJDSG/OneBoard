# TextTools · ViewModels

维护当前工具、输入/图片、输出与错误，按工具保留内存草稿，并协调生成密钥、查询网络和打开窗口。

- [TextToolsViewModel.swift](TextToolsViewModel.swift) — 工具切换时恢复各自草稿并取消旧请求；执行 AI、JSON、时间戳、JWT 与加解密操作，管理图片导入、密钥生成/保存、本机与公网地址刷新，以及工具窗口和快捷键入口。

草稿按工具只保留在内存；生成密钥记录交由 `CryptoKeyStore` 持久化，窗口关闭不会清空当前输入。

[返回 TextTools](../README.md) · [工程结构](../../README.md)
