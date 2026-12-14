# OneBoard.Data

OneBoard Windows 端统一本地数据底座：SQLite WAL 单写队列、版本化迁移、FTS5 增量检索与内容寻址大对象落盘仓储。

## 文件与子目录

- `OneBoard.Data.csproj`：`.NET 10` 类库工程配置（依赖 `Microsoft.Data.Sqlite`）。
- `Database/`：SQLite WAL 连接管理、强制 PRAGMA 基线与幂等 Schema 迁移。
- `Storage/`：256 KB 以上大对象内容寻址原子落盘仓储 `BlobStorage`。
- `Search/`：基于 SQLite FTS5 的增量索引与 BM25 全文检索服务。
