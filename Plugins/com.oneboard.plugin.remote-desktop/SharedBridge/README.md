# 远程桌面宿主-引擎通信协议

本目录定义 `RemoteDesktop.bundle`（宿主设置页）与独立签名子进程 `OneBoardRemote.app` 之间的私有 IPC 契约。

- [RemoteBridgeProtocol.swift](RemoteBridgeProtocol.swift) 定义 NDJSON 帧格式、状态快照 DTO、用户操作命令与界面事件（单帧上限 256 KiB），同时编入插件包与独立引擎。
