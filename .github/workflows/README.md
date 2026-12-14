# .github/workflows

GitHub Actions 持续集成与构建流水线目录。

## 文件

- `windows-ci.yml`：在 `windows-latest` 上编译 `x86_64-pc-windows-msvc` 与 `aarch64-pc-windows-msvc` Rust 目标、执行 `cargo test`/`cargo bench --test`、构建测试 `.NET 10` 解决方案并上传 Phase 0 验证原型产物。
