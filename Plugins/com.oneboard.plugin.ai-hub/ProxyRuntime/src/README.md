# ProxyRuntime · src

Rust 代理进程入口：接收宿主快照、启动本地模型转发并上报就绪与用量事件。

## 文件

- [main.rs](main.rs) — 从 stdin 读取 [AIProxyRuntime.swift](../../Sources/AIModels/Services/AIProxyRuntime.swift) 组装的启动快照（端口与 claude/codex 供应商），在内存数据库中装载后启动 cc_switch 的 ProxyService，向 stdout 输出 ready JSON 和逐条 usage 计数；同时监听父进程退出与 SIGTERM，避免成为孤儿代理。凭据只随快照进入内存，退出即释放。

[返回 ProxyRuntime](../README.md) · [工程结构](../../../../README.md)
