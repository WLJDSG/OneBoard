# OneBoard.NativeBridge

Windows 端调用 `CoreRust/crates/oneboard-ffi` 动态库的 P/Invoke 桥接层。

## 文件

- `OneBoard.NativeBridge.csproj`：`.NET 10` 类库工程配置（启用 `AllowUnsafeBlocks`）。
- `CoreRustNativeMethods.cs`：对 `oneboard_ffi.dll` 导出 C ABI 函数与 `OneBoardFfiBuffer` 的 `LibraryImport` 声明。
- `CoreRustClient.cs`：托管封装客户端，确保每次调用后立即调用 `oneboard_ffi_free_bytes` 释放 Rust 侧缓冲区。
