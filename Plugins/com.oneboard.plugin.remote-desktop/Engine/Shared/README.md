# Apple 端共享会话

此目录连接 [Rust 内核](../../../../CoreRust/crates/oneboard-remote/) 和两端原生框架，供 macOS、iOS 与 iPadOS 使用。

- [RemoteSession.swift](RemoteSession.swift) 管理发现、邀请、连接、授权、前后台恢复、心跳和退出。同网双方交换完媒体参数后，先就绪的一端可关闭 TLS，另一端继续等待本次 WebRTC 协商，沿用原定超时。
- [RemoteShortCode.swift](RemoteShortCode.swift) 通过限时同网端点完成六位码认证和一次性邀请传递。
- [RemoteQuickConnect.swift](RemoteQuickConnect.swift) 按邀请标识匹配目标，处理冷启动、等待、取消和重试。
- [FirstPairing.swift](FirstPairing.swift) 处理首次确认、设备签名回执与授权结果。
- [SavedRemote.swift](SavedRemote.swift) 在本机钥匙串保存设备密钥和最多 16 项配对，按两端公钥派生独立通道。通道、角色及两把公钥完全匹配时重复确认不改写原授权或有效期。
- [DeviceAccess.swift](DeviceAccess.swift) 绑定主控端系统认证、本次随机挑战和授权策略。
- [RemoteSignaling.swift](RemoteSignaling.swift) 通过局域网 TLS 预共享密钥或加密邮箱传递短时协商消息。
- [RemotePeer.swift](RemotePeer.swift) 连接 H.264 视频轨道、输入通道与独立文件通道，按设备暂停和恢复发送，核对 ICE 路径。
- [RemoteVideoQuality.swift](RemoteVideoQuality.swift) 定义 720p、1080p 和局域网放大时临时使用的高清尺寸及码率上限，将一次采集的画面按各观看端的偏好送入独立编码轨道。
- [RemoteFrameTiming.swift](RemoteFrameTiming.swift) 按单次尝试序号和单调时钟记录单端首帧各阶段耗时，防止取消、重连或旧回调污染。
- [RemoteControl.swift](RemoteControl.swift) 将原生事件与配对确认传给已连接设备，按控制代次同步速启键位、图标和搜索指令。
- [RemoteTransfer.swift](RemoteTransfer.swift) 执行二进制分片、背压、路径限制、摘要核验、隔离标记和不覆盖写入。
- [RemoteWake.swift](RemoteWake.swift) 用户主动连接可信设备时限时请求系统 Bonjour 按需唤醒。
- [RemoteRecovery.swift](RemoteRecovery.swift) 只跟踪已连接的配对会话，网络变更后限时重试，并重新完成身份验证。
- [StandbyRestoreState.swift](StandbyRestoreState.swift) 在宿主插件与独立引擎间共享无敏感信息的待命恢复标记。
