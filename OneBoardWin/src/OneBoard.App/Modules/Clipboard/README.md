# Modules/Clipboard

剪贴板历史核心服务（`hot` 级）。

## 文件

- `ClipboardHistoryService.cs`：Win32 `AddClipboardFormatListener` 零轮询监听、CRLF/LF 归一化去重、256 KB+ 自动落盘 `BlobStorage` 与 SQLite WAL/FTS5 检索。
