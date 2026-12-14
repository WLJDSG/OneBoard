# oneboard-data-core

OneBoard 跨平台共享数据领域核心 Crate，提供有界缓存原语、剪贴板去重、搜索评分与统一 SQLite WAL 迁移基线。

## 目录与文件

- `Cargo.toml`：Crate 配置与 `oneboard-contracts` 依赖。
- `src/`：有界缓存、去重、搜索评分与迁移定义源码。
