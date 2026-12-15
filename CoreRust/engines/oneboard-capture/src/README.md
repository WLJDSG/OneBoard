# oneboard-capture/src

`oneboard-capture` 纯 Rust 抓包引擎源码目录。

## 文件

- `lib.rs`：有界环形缓冲、Mock 规则匹配、HAR 1.2 与 cURL 导出器，以及 `CaptureFlow` JSON 编解码与 HTTP 响应拆分。
- `main.rs`：轻量 HTTP/CONNECT 监听、父进程存活看门狗及可选 HTTPS MITM 调度入口。
- `mitm.rs`：基于 `rcgen` + `rustls` 的动态叶子证书签发、有界证书缓存与 TLS 终结器。
