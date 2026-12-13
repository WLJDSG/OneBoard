# NetworkCapture · Runtime

随应用打包、但不参与 OneBoardKit 编译的抓包运行时资源；由构建脚本锁版本并放入应用包。

- [CaptureProxyGuardian.swift](CaptureProxyGuardian.swift) — 独立代理监护进程：保存系统代理租约，在宿主退出或引擎死亡时恢复原 HTTP/HTTPS 设置，并报告冲突。
- [oneboard_capture.py](oneboard_capture.py) — mitmproxy 12 addon；通过私有 stdio 协议接收命令，向宿主发布请求、响应、流、规则命中及 TCP/UDP/DNS 事件。
- [dependencies.lock.json](dependencies.lock.json) — 锁定 mitmproxy 12.2.3 的 arm64/x86_64 下载地址、SHA-256 与 Python 依赖清单，供打包脚本校验。

[返回 NetworkCapture](../README.md) · [工程结构](../../README.md)
