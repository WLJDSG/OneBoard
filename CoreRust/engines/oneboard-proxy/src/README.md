# oneboard-proxy/src

`oneboard-ai-proxy` 独立子进程入口源码目录。

## 文件

- `main.rs`：从 stdin 载入内存供应商快照启动代理、向 stdout 输出 ready/usage 事件，并支持 Unix/Windows 双端优雅退出。
