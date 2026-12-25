# 个人信令邮箱

本目录在用户启动跨网协商后，按配对双方的设备 ID 和 32 位十六进制频道传递已加密的信令。

- `RemoteMailbox.swift` 定义启动、发送和停止的接口，核对地址，限制每个邮箱待发密文最多 128 条、1 MiB、90 秒。
- `CloudMailbox.swift` 通过 CloudKit 私有库的 `RemoteInvitesV1` 专用区域交换 `EnvelopeV1`，按页读取变更，切换 iCloud 账号或停止时丢弃内存游标和待发消息。
- `WorkerMailbox.swift` 管理个人 Worker 的设备授权、WSS 连接、密文路由和接收回执。同一设备的多个会话共享票据和连接，最后一个会话退出时关闭。
- `SignalingEndpointResolver.swift` 校验并缓存 Ed25519 签名的 `remote-endpoints.json` 信令入口清单（内置 `signal.hhdks.top` 兜底），支持防回滚与连接失败时多源刷新切换（主入口 `/v1/endpoints` → 插件仓库 Release → 默认入口 `/v1/endpoints`）。
- `WorkerTransport.swift` 校验个人 Worker 地址，完成一次性挑战签名、短票据请求和 WSS 握手。拒绝重定向，禁用持久化缓存和 Cookie。
- `RelayLease.swift` 负责单次会话的本机费用同意、短期凭证、续签、状态复核和退出清理。
- `RelayCoordinator.swift` 核对实号验收签名，协调配对双方在直连失败、凭证续期和恢复直连时切换 ICE 连接。
- `SelfHostedTurnRelay.swift` 协调局域网、IPv6 与 Cloudflare STUN 直连优先策略；直连失败时自动向已鉴权的 `PublicSignal` Worker 领取 10 分钟临时 HMAC TURN 凭据并切换兜底（零用户配置，密钥不入仓库）。
- `check-relay.sh` 用隔离的 HTTP 响应验证双方独立领证、重放、续签、撤销、用量失效及请求未完成时切回直连。

## 接入

调用方完成配对、授权及信令加密后使用 `start()`、`send(_:)`、`stop()`。密文长度为 24 至 48,128 字节。接收回调负责认证、校验设备和会话、检查期限与去重。传输回执表示已交给回调，控制、文件和观看各自需要本机授权。画面、文件和键鼠数据走已协商的 WebRTC 通道。

同网发现优先。启用 CloudKit 的两端使用同一 iCloud 账号及相同容器环境。CloudKit 只传递加密协商消息，跨网直连由 WebRTC 使用设备自身可达的地址建立。该路径不使用第三方 STUN 或 TURN，双方都在 IPv4 NAT 后或防火墙阻止入站通信时可能无法连通。CloudKit 出错即结束本次请求，已有个人服务配置的设备仅在没有启用 CloudKit 时使用原服务。

CloudKit 使用容器 `iCloud.com.oneboard.mac`。打包目标应持有对应的 iCloud 和 CloudKit 权限，只有签名与配置匹配时才设置 Info.plist 的 `OneBoardCloudSyncAvailable`。macOS 另检查签名权限。生产环境需要先部署私有库记录类型 `EnvelopeV1`，字段包括字符串 `channel`、`sender`、`recipient`，日期 `expiresAt` 和二进制 `ciphertext`。

个人 Worker 地址形如 `https://<script>.<account>.workers.dev`。设备 ID 与签名公钥须已在同一部署登记。所有者可显式调用 `registerPeer(publicKey:role:)` 或 `revokePeer()` 管理对端。设备私钥只用于本地 Ed25519 签名，服务端接收挑战证明。信令和用量查询共用同一张短期票据。

## 可选中继

只有在本机用户同意指定账户和 Worker 的费用风险、直接连接失败后才创建 `RelayLease`。接口依赖[账户服务的中继配置与核验](../../Cloudflare/README.md)。本机同意不得由对端信令填充。被控端使用 `reserve()` 及 `renew()` 申请桌面档预留，单对设备总出站上限为 6 Mbps。通过已认证的加密信令发送 `grant.invitation`，另一端以 `claim(_:)` 换取独立凭证。两端必须分别限速，禁止转发或持久化凭证。

持有租约期间会复查账户与账期，并独立设置凭证和快照截止时间。应用恢复活动时应调用 `verify()`。到达 `renewAt` 时由被控端请求下一代，重启 ICE 并确认双方更新成功。发生异常时 `onStop` 必须立即关闭本地 TURN 连接。退出、撤回授权、恢复直连时先停止中继流量，再调用 `await release()`，最后关闭信令。释放后不可复用该实例。运行 `bash Plugins/com.oneboard.plugin.remote-desktop/Engine/Cloud/check-relay.sh` 验证离线逻辑。

### 实号验收与媒体接入

正式程序默认无 `OneBoardRelayVerificationKey` 和账户验收证明。只有完成实号及用量授权验收后，才可将受信的 Ed25519 验证公钥以无填充 base64url 放入签名应用的 Info.plist。证明按下列字段逐行编码为 UTF-8，用 LF 分隔且末尾无换行。验收证明有效期上限 30 天，不能替代用户同意或 Worker 的实时预算决定。签名私钥不得存入客户端。

```text
oneboard-relay-v1
verified-account-v1
<账户 ID>
<个人 Worker 主机名>
<被控端 ID>
<主控端 ID>
<过期 Unix 毫秒>
```

通过已验证的个人邮箱协商时，[RemotePeer](../Shared/RemotePeer.swift) 在应用对端视频参数后才可请求中继。信令超时不会触发计费。控制包 `relay` 针对当前代次完成双方确认后才推进 ICE 代次，每一代先关闭旧连接，再以各自的新凭证建立连接。切换期间暂停输入和文件，重新建连时短暂中断画面。重新选中直连候选时清除 TURN 配置并释放双方租约。若验收缺失、预算无法验证或凭证过期，不允许继续用旧凭证转发。
