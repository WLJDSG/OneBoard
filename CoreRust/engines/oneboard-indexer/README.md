# oneboard-indexer

OneBoard 低优先级全盘文件扫描与增量索引 Worker（按需启动、完成后退出 0 常驻）。

## 文件

- `Cargo.toml`：独立二进制 Crate 配置。
- `src/lib.rs`：忽略构建目录规则、有界批处理扫描与 SHA-256 指纹计算。
- `src/main.rs`：命令行入口，输出 JSONL 供宿主写入统一 SQLite FTS5。
