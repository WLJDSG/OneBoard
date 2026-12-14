# OneBoard.Data/Database

统一 SQLite WAL 连接管理与版本化表结构迁移模块。

## 文件

- `SqliteConnectionManager.cs`：强制执行 `WAL`/`NORMAL`/`busy_timeout=5000`/`cache_size=-16384`/`temp_store=MEMORY`，提供单写串行事务队列、并发只读查询与内存减压页缓存收缩。
- `MigrationManager.cs`：与 `CoreRust/crates/oneboard-data-core` 对齐的幂等版本化 Schema 迁移执行器。
