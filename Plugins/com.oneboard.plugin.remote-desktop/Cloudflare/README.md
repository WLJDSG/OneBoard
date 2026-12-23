# 个人邀请与 TURN 服务

这里包含远程桌面的 Cloudflare Worker 模板：面向普通用户内置的**多用户公共加密信令** [PublicSignal/](PublicSignal/)（零注册、Ed25519 自证身份、每设备独立 SQLite Durable Object，`RELAY_POLICY=disabled`），以及供单人账户使用的个人 Worker 模板（含账户级预算与可选 TURN 凭证管理）。画面、按键和文件不经过 Worker。

| 文件 | 职责 |
| --- | --- |
| [worker.mjs](worker.mjs) | 模块 Worker、SQLite Durable Object、休眠 WebSocket 以及到期回收 |
| [wrangler.jsonc](wrangler.jsonc) | 个人模板的绑定和首次 SQLite 迁移，默认关闭中继 |
| [protocol.mjs](protocol.mjs) | 有界 JSON 解析、票据摘要、Ed25519 签名验证和错误响应 |
| [account.mjs](account.mjs) | 绑定所有者、注册设备、限流、撤销、账户表与过期回收 |
| [service.mjs](service.mjs) | REST 路由、设备间的加密信令收件箱、确认及限额 |
| [relay.mjs](relay.mjs) | 账户用量签名、租约预留、幂等处理、凭证续签和主动撤销 |
| [turn.mjs](turn.mjs) | 仅调用指定的 Cloudflare 凭证签发、撤销 API，过滤 RTC 服务地址 |
| [policy.mjs](policy.mjs) | 源码模式下关闭中继，避免缺少共享策略时误发凭证 |
| [stage.mjs](stage.mjs) | 在仓库构建缓存里组合模板与 Rust Wasm，不访问账户或部署 |
| [deploy-personal.sh](deploy-personal.sh) | 免 OAuth 自部署个人免费邀请 Worker 脚本（固定 `RELAY_POLICY=disabled`，支持 `--dry-run` 预检） |
| [service.test.mjs](service.test.mjs) | 在内存 SQLite 上运行离线测试，生成临时设备密钥并注入本地 TURN 测试响应 |

## 离线验证

从仓库根目录使用 Node 26。测试不安装 npm 包，不需要云端凭据。完整测试直接调用 [Rust 账户预算](../../../CoreRust/crates/oneboard-remote/src/budget.rs) 的编译结果，没有备用 JavaScript 算法。

```sh
nice -n 10 cargo build --locked -j 4 --manifest-path CoreRust/Cargo.toml --release --target wasm32-unknown-unknown -p oneboard-remote
node --test Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/service.test.mjs
node Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/stage.mjs
```

若使用独立的 Cargo 输出路径，可设置 `ONEBOARD_REMOTE_WASM` 指向已验的 `oneboard_remote.wasm`。完整模板输出到 `.build-work/remote/Worker/`。仅验邀请可运行下面的命令。这个模式会明确跳过需要 Wasm 的中继测试，模板输出到 `.build-work/remote/WorkerInvitation/`。

```sh
ONEBOARD_INVITATION_ONLY=1 node --test Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/service.test.mjs
node Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/stage.mjs --invitation-only
```

### 免 OAuth 自部署免费个人邀请 Worker（方案 A）

1. 在 Mac 上打开「OneBoard 远程桌面 → 设置 → 高级设置 → Cloudflare 邀请」，点击**「复制部署命令」**。
2. 在本机终端执行复制的命令（首次运行按 `npx wrangler` 提示登录自己的免费 Cloudflare 账号，无需绑卡；默认 `RELAY_POLICY=disabled`）。也可先加 `--dry-run` 本地校验。
3. 将终端输出的 `https://<名称>.<子域>.workers.dev` 填入设置页并点击**「验证并绑定」**。本机会用 Ed25519 挑战登录核验 Worker 所有权。
4. 与 iPhone 同网连接时，在同一页面点击「授权这台设备…」，Mac 登记公钥后直接同步 Worker 地址到手机（首次配对会话内即可同步，无需重连）。随后在「设备权限」中开启「允许跨网直连」。

## 部署边界

- 只有取得所选账户的授权及核实脚本所有权后才能部署。每个账户使用唯一的 Worker、`ACCOUNT_LEDGER` 命名空间及 `RemoteAccount` 实例。不要为不同 Mac 创建独立账本。必须在发布时一起写入 `ACCOUNT_ID`、`OWNER_DEVICE_ID`、`OWNER_PUBLIC_KEY`。保持部署名称、对象名称与迁移连续性，禁止覆盖同名无关脚本。公共 `GET /v1/health` 仅表示协议版本，不表示绑定、用量或中继已经可用。
- 绑定由部署端写入，拒绝由第一次匿名访问注册所有者。管理员公钥来自受信任的本机身份，格式为 Ed25519 原始 32 字节，按无填充 base64url 编码。所有设备、会话和请求 ID 使用 16–64 个 ASCII 字母、数字、下划线或连字符。账户 ID 为 32 位小写十六进制。截点、时限和过期时间均为 Unix 毫秒。
- 只有在[方案第 6 节](../../../docs/架构与技术/远程桌面方案.md#6-个人云服务与授权)的实号验证全部通过，且用户明确选择中继之后，才可将 `RELAY_POLICY` 设为 `verified-account-v1`。另需独立用量核验公钥 `USAGE_PUBLIC_KEY` 及 Worker 私密绑定 `TURN_KEY_ID`、`TURN_KEY_API_TOKEN`。不得将令牌放入模板、前端资源、命令历史或日志。用量核验签名私钥不交给 Worker 或任一普通主控设备。
- [Cloudflare 的 TURN 凭证接口](https://developers.cloudflare.com/realtime/turn/generate-credentials/)按会话生成短期凭证。Worker 校验用量、配对和租约，只有被控 Mac 可申请预算。本机用户确认共享以及端到端身份校验由客户端独立完成。授权设备负责验证和加密信令，服务端只接收定向的有界密文，不能从密文本身推断用户已批准查看。
- [Cloudflare 报价](https://developers.cloudflare.com/realtime/pricing/)的每月 1,000 GB 属于账户共享额度。[统计数据不能当作账单](https://developers.cloudflare.com/analytics/graphql-api/)。若没有独立可信的完整账户用量来源，保留关闭状态。模板不包含供应商实号授权、账期数据采集或真实中继流量测试。离线用例不能证明无卡账户可开通、超额后自动停止或不产生费用。

## 接口约定

仅允许原生 HTTPS 或 WSS 客户端。请求不带查询参数，受保护路由使用 `Authorization: Bearer <token>`，POST 与 PUT 需 JSON 对象，空请求使用 `{}`。响应不缓存，错误字段 `error` 为稳定错误码。禁止把票据作为地址参数。

1. 已登记设备通过 `POST /v1/challenges` 发送 `{deviceID}`，获得 30 秒单次 `nonce`。设备签署下方六行 UTF-8 文本，以 LF 分隔且末尾无换行。将无填充 base64url 签名以 `{deviceID, nonce, proof}` 提交到 `POST /v1/sessions`，取得 `{token, expiresAt}`。五分钟内有效，换发会使旧票据与关联 WebSocket 失效。

```text
oneboard-v1
POST
/v1/sessions
<小写主机名>
<deviceID>
<nonce>
```

2. 管理端先在本机核对对方，再调用 `PUT /v1/devices/{deviceID}`，提交 `{publicKey, role, hostID}`。角色为 `viewer` 或 `host`，省略 hostID 默认绑定所有者。已注册设备不能静默换钥。撤销使用 `POST /v1/devices/{deviceID}/revoke`。该绑定保留撤销记录，重新配对需新设备 ID 与密钥。每个部署最多保存 64 条设备记录。
3. 连接 `GET /v1/signals` 的 WebSocket，文本帧为 `{targetID, sessionID, messageID, kind, ciphertext}`，入站增加由服务验证的 `senderID`。接受 `invite / offer / answer / candidate / cancel`，密文为无填充 base64url。接收端确认时发送 `ack`，复用原消息 ID、会话 ID，并把 targetID 设为原发送方，省略密文。客户端要校验密文内身份与路由一致、验证到期时间和去重。每个收件设备待送上限 128 帧、1 MiB、90 秒，先触达即限制。每帧最多 64 KiB，每设备每分钟最多六个邀请。
4. 管理端 `PUT /v1/usage` 传以下字段、`complete: true` 及 `proof`。独立受信核验器只在账户、订阅周期、统计水位和全部共享用量已完整核对后签名。按表中顺序每项一行，无尾换行。数值按十进制非负整数编码，各用量必须互斥且包含免费部分。读取失败时主动 `POST /v1/usage/unavailable` 立即暂停中继。用量缺失、过旧、被篡改、回退或仅含某个 TURN key 均不得按零发证。

```text
oneboard-usage-v1
accountID
periodID
periodStart
periodEnd
observedAt
turnBytes
sfuBytes
adapterBytes
```

5. 被控 Mac 申请 `POST /v1/relay/leases`，提交 `{sessionID, peerID, epoch, consentVersion: 1, requestID, rateClass}`。费率档位 `desktop`、`economy` 分别假设每对设备合计 6 和 2 Mbps，双方需主动限速。租约最长 120 秒。续签在到期前 45 秒内调用 `POST /v1/relay/leases/{leaseID}/renew`，请求体为 `{requestID, consentVersion: 1}`。续签产生新租约，重叠时段同时计入预留。签发失败、撤销或失联时也保留未统计预留，直到水位覆盖，幂等记录额外保留到租约到期后至少十分钟。上限 1,024 份，满时拒绝新增。
6. Mac 通过认证的邀请通道把租约 ID 交给配对设备。两端各自 `POST /v1/relay/leases/{leaseID}/credentials` 提交 `{requestID}` 领取本人 `{iceServers, expiresAt}`。签发前预留五秒供应商请求时间，剩余有效期不足 60 秒时拒绝。相同租约每端只签一次，重复申请不重新返回密钥。结束时对仍有效的各代租约调用 `POST /v1/relay/leases/{leaseID}/release` 并主动停流。上游撤销失败由闹钟限时重试。关闭租约不等于供应商已立即断流。
7. 服务所有者调用 `POST /v1/service/disable` 将这个部署置为停用，失效全部票据并进入撤销流程。此操作不会删除用户账户资源。普通的本机关闭中继应释放当前租约并停止新申请，无需停用整套服务。

### 运行期间的状态检查

`POST /v1/relay/status` 接收已绑定的 `accountID` 和可选 `leaseID`。发起前限被控端查询，持有租约后仅限其中的两端。返回 `policyVersion、serverTime、observedAt、periodID、periodEnd` 及选定租约的设备、会话、代次和时限，不返回用量明细。调用者应核对会话并在快照失效、查询失败或撤销时停止中继。

## 仍需实测

[本次无付款方式的测试账户](../Verification/README.md)在 Realtime 激活结算时需要卡或 PayPal，未开通。仍需在另行获准且符合条件的环境中验证个人权限、SQLite 迁移、WebSocket 休眠恢复、过期闹钟、真实凭证和转发、撤权及跨运营商连接。验证时限制测试数据和时长，不尝试耗尽免费额度。
