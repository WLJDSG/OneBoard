# 公共加密信令服务（PublicSignal）

面向普通用户的「一个开关」跨网直连信令 Worker。基于 Cloudflare Workers Free + SQLite-backed Durable Objects（0 元、不绑卡、超额硬停）。

- **直连优先与可选兜底 TURN**：默认 `RELAY_POLICY=disabled`，优先局域网、IPv6 与 Cloudflare STUN 端到端直连；若通过 Cloudflare 加密 Secret 配置了 `TURN_HOST`、`TURN_PORT` 与 `TURN_SECRET`，可在直连失败时通过已鉴权的 `POST /v1/turn-credentials` 签发 10 分钟 RFC 8489 HMAC-SHA1 临时凭据（带每设备 10 分钟 6 次限频，可选 `TURN_ALLOWED_DEVICES` 白名单，密钥不入仓库）。
- **零注册、自证身份**：每台设备拥有独立的 SQLite Durable Object（按 `deviceID = hex(SHA-256(Ed25519 公钥)[0..<16])` 隔离）。登录时核验 `publicKey` 哈希与 `deviceID` 一致，并用 Ed25519 签名验证一次性 `nonce`，服务端无需提前登记设备，也无法伪造或读取他人的收件箱。
- **端到端密文**：仅转发客户端 `AES-GCM` 加密后的有界握手包（≤ 64 KiB、TTL 90 秒、每台设备最多暂存 128 帧 / 1 MiB）。
- **无敏感日志**：禁用 `observability`，不记录 IP、明文身份、屏幕画面或配对信息。
- **多域名平滑切换与迁移下发**：`PROXY_HOST` 支持逗号分隔多个域名（例如 `signal.hhdks.top,signal2.hhdks.top`），命中 `X-OneBoard-Proxy-Host` 时透传 `X-OneBoard-Signed-Host` 供新旧入口并行过渡；可选配置 `SIGNED_ENDPOINTS_JSON`（≤ 8 KiB）后，`GET /v1/endpoints` 会以 `no-store` 原样下发 Ed25519 签名的入口清单，未配置时返回 404。

| 文件 | 职责 |
| --- | --- |
| [wrangler.jsonc](wrangler.jsonc) | Worker 名称、SQLite Durable Object 绑定（`SIGNAL_HUB`）与 `RELAY_POLICY=disabled` |
| [worker.mjs](worker.mjs) | 路由、Ed25519 自证鉴权、休眠 WebSocket 与每设备隔离的 `SignalHub` |
| [service.test.mjs](service.test.mjs) | 基于 `node:sqlite` 的离线单测（覆盖鉴权、多用户隔离、去重、确认与 90s 清理） |

## 离线测试

```sh
node --test Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/PublicSignal/service.test.mjs
```
