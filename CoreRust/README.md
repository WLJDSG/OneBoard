# CoreRust

OneBoard 跨平台共享 Rust Cargo Workspace，承载进程内轻量领域内核（`crates/`）、独立高负载引擎子进程（`engines/`）与 `Criterion` 微基准测试套件（`benches/`）。

## 目录与文件

- `Cargo.toml` / `Cargo.lock`：Workspace 成员、共享依赖版本与 Release 编译配置。
- `crates/`：进程内轻量共享领域内核（`oneboard-contracts`、`oneboard-text-core`、`oneboard-data-core`、`oneboard-sync-core`、`oneboard-remote`、`oneboard-ffi`）。
- `engines/`：按需启停的独立高负载引擎子进程（已迁入 `oneboard-proxy`）。
- `benches/`：基于 `Criterion` 的核心算法、清单扫描与同步规划微基准测试套件。
