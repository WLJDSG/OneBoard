# 本机通信

宿主与 MCP 桥接进程共用的 macOS 适配层。

- [LocalEndpoint.swift](LocalEndpoint.swift) 管理当前登录用户的私有 Unix 流套接字。
- [PeerIdentity.swift](PeerIdentity.swift) 核对双方进程、登录会话、签名和标准流的来源。
- [BridgeGreeting.swift](BridgeGreeting.swift) 定义标准流证明、配置来源与兼容旧版的随机字段的定长前导。
