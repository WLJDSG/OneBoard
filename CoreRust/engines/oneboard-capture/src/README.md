# oneboard-capture/src

`oneboard-capture` 纯 Rust 抓包引擎源码目录。

## 文件

- `lib.rs`：有界环形缓冲、Mock 规则匹配、HAR 1.2 与 cURL 导出器。
- `main.rs`：轻量 HTTP/CONNECT 监听与父进程存活看门狗入口。
