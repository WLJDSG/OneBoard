# Core · NativeBridge

macOS 宿主与 `CoreRust`（`liboneboard_ffi.dylib`）的跨语言动态桥接层。

## 文件

- [CoreRustBridge.swift](CoreRustBridge.swift) — 动态加载 `liboneboard_ffi.dylib`，封装 JSON 格式化、离线隐私脱敏、Markdown 洗表、搜索评分与 `.obbackup` 加解密 C-ABI 调用，并在拷贝返回值后立即释放 Rust 堆缓冲。自动化契约按需从应用内单独验签的 `OneBoardAutomation.dylib` 加载，固定路径，忽略开发环境变量。
