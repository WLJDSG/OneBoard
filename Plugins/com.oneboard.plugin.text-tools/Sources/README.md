# Sources

文本与密码工具插件源码。

- `TextToolsCoreRustBridge.swift`：独立插件侧 `liboneboard_ffi.dylib` 动态桥接，优先将 JSON 格式化、隐私脱敏与洗表路由至 `CoreRust` 共享内核，缺失时自动回退至 Swift 存量实现。
- `LocalTextTransformService.swift` / `TextToolService.swift`：离线脱敏、洗表、JSON/时间戳/加解密工具服务。

[返回插件目录](../README.md)
