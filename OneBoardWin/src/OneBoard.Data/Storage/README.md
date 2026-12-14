# OneBoard.Data/Storage

内容寻址外部大对象落盘存储模块。

## 文件

- `BlobStorage.cs`：定义 256 KB 大对象落盘阈值，提供按 SHA-256 分片去重与原子重命名写入，避免截图与附件常驻内存。
