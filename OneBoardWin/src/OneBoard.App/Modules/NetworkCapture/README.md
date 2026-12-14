# Modules/NetworkCapture

Windows 抓包模块（独立进程运行纯 Rust `oneboard-capture`，严禁引入 Python/`mitmproxy`）。

## 文件

- `MitmCertificateManager.cs`：MITM CA 证书生成、DPAPI 保护私钥、`CurrentUser\Root` 安装与 `--cleanup-mitm-cert` 卸载清理。
- `SystemProxyLeaseGuard.cs`：基于 `WinInetProxyConfigurator` 的代理租约守护，确保启动快照、退出还原与崩溃自愈。
- `WinInetProxyConfigurator.cs`：读写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings` 注册表并调用 `wininet.dll` `InternetSetOption` 即时广播生效。
- `NetworkCaptureService.cs`：独立子进程 `oneboard-capture` 生命周期管理，停止即退出实现 OS 级物理内存归零。
