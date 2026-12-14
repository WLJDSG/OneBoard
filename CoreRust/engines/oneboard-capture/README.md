# oneboard-capture

OneBoard 纯 Rust 独立抓包、Mock 与断点引擎（双端同步替代 `mitmproxy` / Python 运行时）。

## 设计要点

- 严格有界环形缓冲区（默认 512 条，单条正文预览上限 256 KB），抓包态内存控制在 10–15 MB。
- 仅在开启抓包时由宿主按需拉起，停止即退出归零；内置 `--parent-pid` 看门狗，宿主崩溃时自动退出防僵尸。
- 支持 Mock 规则匹配、HAR 1.2 导出与 cURL 命令生成。

## 文件

- `Cargo.toml`：独立二进制 Crate 配置。
- `src/lib.rs`：有界抓包会话、Mock 规则引擎、HAR 1.2 与 cURL 导出器及单元测试。
- `src/main.rs`：轻量 HTTP/CONNECT 代理监听与父进程存活看门狗入口。
