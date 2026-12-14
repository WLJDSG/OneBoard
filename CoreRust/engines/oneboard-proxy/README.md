# oneboard-proxy

由 `Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/` 平滑迁入的独立 AI 请求代理子进程（`oneboard-ai-proxy`），供 macOS 与 Windows 双端共用。

## 目录与文件

- `Cargo.toml` / `Cargo.lock`：独立锁定的 Rust 可执行文件构建清单（依赖 `cc-switch` 与 `rustls`）。
- `src/`：跨平台代理进程入口源码（Unix 父进程退出检测 / Windows Job Object 托管）。
