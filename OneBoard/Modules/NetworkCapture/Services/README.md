# NetworkCapture · Services

承担抓包引擎生命周期、证书与系统代理接管、GRDB 持久化、导入导出及 AI/编码交付；视图不直接接触引擎或数据库。

- [CaptureRuntime.swift](CaptureRuntime.swift) — 组装 mitmproxy 启动参数，管理子进程与私有命令通道；有界事件解码、收件箱把批量事件交给主线程。
- [CaptureSystemProxy.swift](CaptureSystemProxy.swift) — 选择网络服务、启动 guardian 接管系统代理，等待恢复并汇报代理冲突。
- [CaptureCertificate.swift](CaptureCertificate.swift) — 检查本机 CA 是否存在并被 SSL 信任，计算 SHA-256 指纹，执行安装与私钥文件权限收紧。
- [CaptureBandwidthRelay.swift](CaptureBandwidthRelay.swift) — 逐字节 TCP 中继，按连接施加双向背压限速，不解码 TLS/应用负载。
- [CaptureRepository.swift](CaptureRepository.swift) — GRDB 表结构与迁移，会话、请求、收藏、流和规则的读写与配额检查。
- [CaptureTransfer.swift](CaptureTransfer.swift) — cURL 文本生成、HAR/JSON 导出导入，以及含 `TASK.md`、`EVIDENCE.txt` 的交接目录。
- [CaptureCurlParser.swift](CaptureCurlParser.swift) — 有界的 cURL 分词与请求还原；不调用 shell、不读取 `@file`。
- [CaptureReplayVariables.swift](CaptureReplayVariables.swift) — 从 JSON 响应按路径提取变量，并在批量重放前替换 URL、Header 与正文。
- [CaptureProjectSnapshot.swift](CaptureProjectSnapshot.swift) — 把目标项目复制到独立工作区，跳过符号链接与缓存，并限制路径和文件规模。
- [CaptureCodingAgent.swift](CaptureCodingAgent.swift) — 仅以结构化参数运行本机 Codex/Claude Code CLI，提示词走 stdin，收集日志、结果和 diff。

[返回 NetworkCapture](../README.md) · [工程结构](../../README.md)
