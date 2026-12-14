# oneboard-ffi

OneBoard 跨平台 C-ABI 导出 Crate，为 Windows（`.NET 10` via `csbindgen`）与 macOS（Swift via C Header）提供统一原生边界。

## 目录与文件

- `Cargo.toml`：Crate 配置（`cdylib`/`staticlib`/`rlib`）及 `csbindgen` 构建依赖。
- `build.rs`：编译期调用 `csbindgen` 生成 C# P/Invoke 绑定代码。
- `include/`：供 Swift/C 调用的 C 头文件。
- `src/`：C-ABI 导出函数实现与单元测试。
