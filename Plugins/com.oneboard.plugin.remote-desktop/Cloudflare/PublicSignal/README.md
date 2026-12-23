# 公共加密信令服务（PublicSignal）

面向普通用户的「一个开关」跨网直连信令 Worker。基于 Cloudflare Workers Free + SQLite-backed Durable Objects（0 元、不绑卡、超额硬停）。

- **无 TURN 中继**：强制 `RELAY_POLICY=disabled`，画面、键鼠、文件全部走设备间 WebRTC 端到端加密直连。
- **零注册、自证身份**：每台设备拥有独立的 SQLite Durable Object（按 `deviceID = hex(SHA-256(Ed25519 公钥)[0..<16])` 隔离）。登录时核验 `publicKey` 哈希与 `deviceID` 一致，并用 Ed25519 签名验证一次性 `nonce`，服务端无需提前登记设备，也无法伪造或读取他人的收件箱。
- **端到端密文**：仅转发客户端 `AES-GCM` 加密后的有界握手包（≤ 64 KiB、TTL 90 秒、每台设备最多暂存 128 帧 / 1 MiB）。
- **无敏感日志**：禁用 `observability`，不记录 IP、明文身份、屏幕画面或配对信息。

| 文件 | 职责 |
| --- | --- |
| [wrangler.jsonc](wrangler.jsonc) | Worker 名称、SQLite Durable Object 绑定（`SIGNAL_HUB`）与 `RELAY_POLICY=disabled` |
| [worker.mjs](worker.mjs) | 路由、Ed25519 自证鉴权、休眠 WebSocket 与每设备隔离的 `SignalHub` |
| [service.test.mjs](service.test.mjs) | 基于 `node:sqlite` 的离线单测（覆盖鉴权、多用户隔离、去重、确认与 90s 清理） |

## 离线测试

```sh
node --test Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/PublicSignal/service.test.mjs
```
