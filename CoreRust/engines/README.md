# CoreRust/engines

OneBoard 按需启停的独立高负载引擎子进程源码目录（空闲/停止即退出，实现 OS 级 0 MB 常驻）。

## 子目录

- `oneboard-proxy/`：AI Hub 本地聚合代理独立引擎（已从 `Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/` 迁入统一维护）。
- `oneboard-capture/`：纯 Rust MITM 抓包、Mock 与断点引擎（替代 `mitmproxy`/Python，抓包态 10–15 MB）。
- `oneboard-indexer/`：低优先级全盘文件扫描与增量索引 Worker（输出 JSONL 写入统一 SQLite FTS5）。

- [oneboard-files/](oneboard-files/README.md) 归档与批量命名工作进程。
