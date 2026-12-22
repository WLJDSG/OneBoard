# .github/workflows

GitHub Actions 持续集成与构建流水线目录。

## 文件

- `windows-ci.yml`：在 `windows-latest` 上编译 `x86_64-pc-windows-msvc` 与 `aarch64-pc-windows-msvc` Rust 目标、执行 `cargo test`/`cargo bench --test`、构建测试 `.NET 10` 解决方案并上传 Phase 0 验证原型产物。
- `action-catalog.yml` 在推送和拉取请求中只读检查 M0 动作目录差异，不加载插件。
- `calendar-holidays.yml` 在日历年度文件和共享解析器变更时比对历史数据并校验快照，不执行发布。
