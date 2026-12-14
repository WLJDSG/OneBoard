# oneboard-sync-core

OneBoard 跨平台同步与加密备份核心 Crate，提供 `.obbackup` v1 加密容器、WebDAV 三路增量同步规划与断点续传分片状态机。

## 目录与文件

- `Cargo.toml`：Crate 配置与纯 Rust 密码学依赖（`aes-gcm`/`pbkdf2`/`hmac`/`sha2`/`rand`）。
- `src/`：加密备份、增量同步与断点续传源码。
