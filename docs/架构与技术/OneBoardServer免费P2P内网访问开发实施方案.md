# OneBoard Server 免费 P2P 内网访问开发实施方案

> 2026-12-24 · 方案与开发交接 · V1（待实施）
>
> 基线：OneBoard `main`，提交 `99c616e`（远程桌面插件 0.2.0 / 官方插件目录 1.0.27）。当前工作区有与本方案无关的未提交改动，本次仅进行方案归档，不修改已有功能、发布配置或真实网络。本文所有新增目录、接口、配置、资源指标及验收场景均为实施目标，不是已实现或已通过的结果。

## 1. 产品目标、边界与发布定义

将 OneBoard 的跨网信令、身份信任、WebRTC 数据通道和跨平台 Rust 能力扩展为自托管家庭服务。用户在 NAS Docker 运行 OneBoard Server，在外通过 Safari/Chrome 打开域名即可进入服务中心，无需安装 OneBoard App、WARP、VPN 或浏览器扩展。保留家庭原有 Lucky + Nginx + 内网 DNS，优先由浏览器和 NAS 直接建立 WebRTC 数据通道。

### 1.1 V1 锁定决策

| 决策 | V1 实施标准 |
| --- | --- |
| 产品形态 | 独立 OneBoard Server（Linux Docker）和 OneBoard Web（浏览器），不依赖 Mac 在线、不改现有 macOS/移动端发布路径 |
| 网络 | 同网可达时直接连接，跨网采用 ICE + 免费公共 STUN；确认双方选中非 relay 候选后才允许业务数据 |
| 免费 | Workers Free + SQLite Durable Objects + 免费 STUN；无 TURN、无收费中继、无 Cloudflare Tunnel 网页业务代理、无自动升级套餐 |
| Web 部署 | 独立 Cloudflare Worker 的 Static Assets 托管 Web 客户端，同域承载浏览器认证和信令；测试期免费 `workers.dev`，正式可绑定用户拥有的域名 |
| 家庭服务接入 | NAS 对本机管理员配置的服务 ID、固定上游地址及允许路径发起请求；可复用 Lucky/Nginx，不暴露任意 LAN IP/端口 |
| 主交付 | 浏览器登录、配对与撤权、NAS 在线状态、授权服务列表、至少一个真实内网服务或受控演示服务的只读 HTTP/API 访问、二进制流下载、直连状态及原因 |
| 原生网页 | 优先使用 OneBoard Web 的服务适配界面；V1 不承诺无修改透明代理任意第三方 Web 应用，不把远端 HTML/JS 直接执行在认证门户 origin |
| 失败 | 有界重试直连，失败明确提示，不偷偷转发数据、不把费用风险转移给其他提供商 |
| 数据 | Cloudflare 只承载静态资源、认证所需数据及有界加密信令，不承载 V1 的 HTTP Body、文件、画面、键鼠或其他家庭业务数据 |
| 安全 | 默认未绑定不可访问；浏览器信任由 NAS 所有者首次批准；退出、撤销、到期、身份或路径不明立即停止业务 |

### 1.2 范围划分

**V1 必做**：容器安装与本地初始化、拥有者首次配对、浏览器可信身份、加密信令、STUN/ICE 直连、直连判定、有界二进制 RPC/下载、一个兼容服务接入（可先使用自有 Nginx 夹具再经授权接入真实 NAS 服务）、服务 ACL、断线恢复、拒绝/撤权/故障状态、免费额度保护、实机验证。

**V1 不做**：自动 TURN、公共业务流量反向隧道、付费服务器、虚拟网卡或 VPN、任意 TCP/UDP 端口代理、原生 MySQL/Redis/SSH 客户端直连、全功能 NAS 文件管理与上传删除、磁盘全盘索引、远程浏览器容器、任意 Web 应用的透明反向代理、常驻媒体转码、账户云同步、对现有 Mac 远控协议及发布版的破坏性变更。

**发布标准**：只在预算限制内提供免费直连。不同运营商 NAT、防火墙或无可达路径会使 P2P 失败；不是公网 Web 服务 SLA，不保证 100% 跨网可达。免费连接成功与未选中中继都必须有实机证据；未通过时保留开发预览，不宣称已交付家庭内网穿透。

## 2. 当前代码盘点和复用边界

先阅读[远程桌面技术方案与开发交接](远程桌面技术方案与开发交接.md)、[远程桌面实现方案](远程桌面方案.md)、[远程桌面开发与真机验收清单](远程桌面开发与真机验收清单.md)。现有 Swift 引擎主要服务 Apple 原生远控，不应被复制进 Docker；现有公共信令为原生可信设备提供跨网连接协商，强制关闭 TURN。当前资料中跨运营商蜂窝直连等仍需真机复核，方案不得将源码存在等同于已实测可用。

| 现有资产 | 现在的职责 | 本项目复用方法及限制 |
| --- | --- | --- |
| [CoreRust/](../../CoreRust/README.md) 与 [oneboard-remote](../../CoreRust/crates/oneboard-remote/README.md) | Cargo Workspace；pairing、protocol、session、routing、budget 等轻量规则，提供 Rust/C ABI/Wasm 消费接口 | 优先调用现有原生短码、消息边界、会话去重及路由规则；通用能力缺口先提取小接口、加测试后复用。不要让 LAN 服务依赖远控屏幕几何、键鼠代次等业务专属类型 |
| [PublicSignal/](../../Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/PublicSignal/README.md) | 多用户隔离、Ed25519 自证身份、SQLite DO、休眠 WSS、密文邮箱及速率/TTL 控制 | 复用信令公共实现和离线用例，以独立 Worker 名称、DO 命名空间、凭据和路由发布；现有公共 Worker 不承担 NAS 流量，不扩大其权限 |
| [WorkerTransport.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Cloud/WorkerTransport.swift)、[WorkerMailbox.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Cloud/WorkerMailbox.swift) | 挑战、短票据、签名证明、WSS、密文路由及确认 | 复用协议与鉴权规则，新增 Rust 传输适配和浏览器适配；现有原生 WSS 使用 `Authorization` 和 `X-OneBoard-Device`，浏览器 API 不能设置任意握手请求头，必须有独立兼容入口 |
| [RemoteSignaling.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Shared/RemoteSignaling.swift)、[RemotePeer.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Shared/RemotePeer.swift) | 协商、公共 STUN、WebRTC 原生 Apple 库、events/files 通道、候选摘要 | 复用信令语义、ICE 诊断、通道与回收设计，不直接链接 Apple WebRTC framework；Linux WebRTC 另行选择具备 SCTP/DTLS、IPv4/IPv6、ARM64/AMD64 支持的实现 |
| [RemoteRecovery.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Shared/RemoteRecovery.swift)、[RemoteTransfer.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Shared/RemoteTransfer.swift) | 网络切换恢复、文件分片、背压、路径校验及摘要校验 | 迁移为共享协议规范、测试向量和纯规则，平台实现各自适配，不复制桌面文件权限或系统接口 |
| [Cloudflare 个人模板](../../Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/README.md)、[RelayCoordinator.swift](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Cloud/RelayCoordinator.swift) | TURN 授权、短凭证、预算及清理 | 只保留后续架构扩展点。V1 不引入 TURN 凭证签发、实际 relay 请求或支付能力 |
| [浏览器探针](../../Plugins/com.oneboard.plugin.remote-desktop/Verification/probe.js)、[验收记录](../../Plugins/com.oneboard.plugin.remote-desktop/Verification/README.md) | 合成对端与候选类型探测 | 参考 `RTCPeerConnection.getStats()`、随机负载和双端路径断言；原探针强制 TURN，仅参考思路，V1 不调用 TURN、不复用其私密参数表单 |
| [现有网关插件](../../Plugins/com.oneboard.plugin.gateway/README.md) | 本机网关、DNS 方案切换 | 不借用插件 ID 或 Helper 权限；它不是家庭内网穿透服务 |
| [CoreRust/engines](../../CoreRust/engines/README.md) | 按需启动的独立重载引擎 | 借鉴独立进程和资源调度。NAS 为明确开启的 24 小时专用服务，不能将其常驻策略扩大到 Mac/Windows 宿主 |

### 2.1 必须先解决的互操作缺口

- 当前 PublicSignal `RELAY_POLICY=disabled`，信令密文/每设备邮箱与 ID 校验可复用，但零注册自证身份不是家庭资源访问授权；新增所有者绑定与 NAS 的资源权限二次判定。
- 现有短码 `opaque-ke` 原生依赖和 Wasm 导出范围不等于浏览器已有 OPAQUE 客户端。Phase 0 比对现有配对协议和跨平台构建，选择已审计的浏览器兼容实现；无法复用时，采用经本项目安全评审的高熵一次性邀请、标准密码原语和固定测试向量，不发明自定义加密协议。
- Rust 现有远控文件规则含 200 MiB 单文件上限及 16 KiB 单包上限，V1 参考同样有界策略，不直接承诺任意大文件、不降低旧远控安全边界。
- 当前 WebRTC Swift 通道、已有角色及短码不等于 NAS Linux/Web 已经联调成功。需独立测试 Safari 与 ARM64/AMD64 Linux 互通、非 relay 候选检查、传输和断线取消。

## 3. 系统架构与部署拓扑

### 3.1 控制面、数据面、管理面

~~~mermaid
flowchart TB
  B["Safari / Chrome<br/>OneBoard Web"] <-->|HTTPS / WSS：认证、加密信令| W["Cloudflare Worker<br/>Static Assets + Signal Adapter"]
  W <--> D["SQLite Durable Objects<br/>有界密文邮箱"]
  N["NAS Docker<br/>OneBoard Server"] <-->|主动 WSS：加密信令| W
  B --- S["免费 Cloudflare STUN<br/>地址候选发现"]
  N --- S
  B <-->|WebRTC DTLS/SCTP 数据通道：仅非 relay| N
  N -->|服务 ID 对应固定内网 HTTP(S) 上游| P["Lucky / Nginx / 已授权服务"]
  A["NAS 本地管理员 CLI / 控制台"] -->|批准、映射、撤销| N
~~~

- **控制面**：Cloudflare 提供用户域名、前端静态文件、短票据、设备路由及有界加密协商。STUN 不传业务数据。真正端到端身份检查在两端，信令服务不得凭自证公钥直接授予服务权限。
- **数据面**：浏览器 WebRTC 与 NAS WebRTC 连接成功，验证真实选中候选无 relay；经过身份/会话绑定的 DataChannel 才能承载授权业务帧。Worker 没有请求转发业务 Body 的 API。
- **管理面**：NAS 管理员本地初始化、配对授权、服务映射及撤销；默认不在公网开放管理端口。V1 无需 Mac 或移动版 OneBoard 已安装；后续可让原生客户端共享同一服务协议，但不作为 V1 前置。

### 3.2 域名与 Lucky/Nginx

测试域名使用独立 Worker 分配的 `<worker>.<account>.workers.dev`；验证成功后由用户购买并确认可控制的 `hhdks.com`，绑定 `home.hhdks.com`。本文的域名、IP、容器名、镜像名均为示例，不代表已经注册、部署或可达。

| 入口 | 解析与访问路径 |
| --- | --- |
| `home.hhdks.com` | 外网 DNS → Worker HTTPS → Web 页面 → NAS P2P |
| `home.hhdks.com/api/*` 与 `/api/signals` | 同一 Worker origin 的认证和 WSS；控制面不接收家中服务请求或文件 |
| `nas.hhdks.com`、`docker.hhdks.com` 等已有内部域名 | 在家继续使用现有私有 DNS、Lucky/Nginx，规则不变；外网 V1 通过 home 门户选择对应服务 |
| 独立服务公网子域名 | 后续可绑定相同 Worker 的每服务启动页；它不是自动透明转发原网站。每 origin 的认证、信任、跨域与 Cookie 隔离需单独验证 |

注意：

1. 若家庭私有 DNS 将所有 `*.hhdks.com` 指向 Nginx，需为 `home.hhdks.com` 增加明确的 DNS 例外，使之解析到 Worker；不要清空原有规则。先确认域名所有权、家庭 DNS 提供方和 Nginx 配置，再经用户授权变更。
2. 测试的 `workers.dev` 和未来的 `home.hhdks.com` 是不同浏览器 origin。浏览器本地密钥、Cookie、Passkey RP ID 等不能默默迁移；正式入口重新完成信任确认，并可撤销旧测试设备。
3. 通过域名首次加载的实际上是 OneBoard Web 客户端，不是 NAS 原网页。域名购买只改变公网入口，不改变 WebRTC NAT 穿透成功率。
4. 无公网 IP 时也可能建立 P2P，但 NAT、运营商网络、UDP 限制和浏览器能力决定路径是否可达；失败不自动开启 Tunnel。

## 4. 工程结构和技术选型

### 4.1 拟新增目录

下列目录为后续创建结构，不是当前仓库内容。增删遵循[开发流程](../开发与发布/开发流程.md#目录与-readme)，每个自有目录配 README，README 只描述本目录职责。

~~~text
OneBoard/
├── OneBoard/                      # 原 macOS 宿主，不改发布路径
├── OneBoardMobile/                # 原 iOS / iPadOS，不作为 V1 前置
├── OneBoardWin/                   # 原 Windows 宿主
├── Plugins/
│   └── com.oneboard.plugin.remote-desktop/
│       └── Cloudflare/PublicSignal/  # 已有信令，提取通用实现时保持原部署兼容
├── CoreRust/                      # 已有共享 Cargo workspace
│   └── crates/
│       ├── oneboard-remote/        # 现有领域规则
│       └── oneboard-lan-core/      # 新增：服务映射、请求边界、LAN 会话规则
└── OneBoardServer/                # 新增：Linux 常驻服务产品
    ├── agent/                     # Rust executable；平台网络、配置、服务适配
    ├── web/                       # TypeScript + Vite（UI 框架待选）；WebRTC 与门户
    ├── cloudflare/                # 独立 Worker、静态资源构建及浏览器信令适配
    ├── deploy/                    # Containerfile/Dockerfile、Compose、部署文档
    └── tests/                     # 跨平台协议向量、夹具、浏览器/NAS 集成与验收
~~~

架构理由：现有 CoreRust `engines/` 面向按需启停的宿主高负载子进程，NAS 服务有独立安装、启动、更新和持续运行生命周期，因此采用顶层产品目录；轻量共享规则仍进入 CoreRust，避免复制到浏览器、Swift、Rust Agent 和 Worker。Cloudflare 原有 JS 信令公共实现如需跨产品共享，先无行为变更提取可复用模块与测试，再由两个部署引用；不得复制整套信令或强制修改现有生产 Worker。若原始内核直接复用不了，记录原因与最小差异。

### 4.2 技术选型与 Phase 0 决策门

| 层 | 推荐 |
| --- | --- |
| Rust Agent | Rust async I/O、TLS/WSS、Linux WebRTC 实现；优先比较可稳定构建、支持 DTLS/SCTP、ICE restart、选中候选统计、ARM64/AMD64 和浏览器互操作的成熟库；先做最小能力实验，暂不锁死依赖 |
| 共享协议 | `oneboard-lan-core` 归属 Rust；具备版本化协议、可复用边界/断言、跨语言黄金测试向量。浏览器适合的纯规则可通过最小 Wasm 绑定或生成契约消费 |
| 浏览器 | TypeScript、Vite 静态构建、原生 WebRTC、WebCrypto、IndexedDB（仅必要的非导出密钥及配置）；实际 UI 实施时按 [OneBoard 设计规范](../产品文档/设计规范.md)及现有 UI 技能设计，无特殊浏览器插件 |
| Cloudflare | 独立 Workers Free、Static Assets、SQLite Durable Objects、Hibernation WebSocket、现有加密信令策略；不引入 Workers Paid、KV、R2、Containers 或 Realtime TURN |
| NAS 状态 | 本地 SQLite（服务、设备权限、吊销、版本和迁移），遵从[跨平台性能与资源管理规范](跨平台性能与资源管理规范.md)。密钥可独立以最小文件权限保护；容器数据不是加密存储的当然保证 |
| 交付 | 独立 AMD64/ARM64 Docker 镜像，版本锁定、语义化版本、构建物料/摘要、可回滚；不影响原插件目录及 Mac 官网版打包链路 |

## 5. 身份、权限与信令协议

### 5.1 首次安装和配对

1. NAS 本地管理员通过容器 CLI 初始化设备身份、所有者与独立部署标识，生成非导出的/受本机权限保护的身份密钥，记录 NAS 公钥指纹。初始没有外网信任设备；禁止默认公开口令。
2. 管理员在 NAS 控制台生成高熵一次性邀请（限定目标、短期限、单次使用、可撤销）；通过本地可信渠道扫码或传递至手机。浏览器确认 NAS 指纹，生成浏览器设备密钥；密钥存放在安全上下文和本地受限存储中，优先不可导出，能力不满足则不允许持久信任。
3. 使用现有经审查的邀请/签名及加密规则或经过评审的等价浏览器实现。邀请信息不得进入 URL 查询、访问日志、Referer、分析埋点或普通持久化存储；若使用 URL fragment 仅作首次传递，使用后立即移除，不在页面引入第三方脚本。
4. NAS 所有者本地批准后，保存绑定的浏览器公钥、NAS 身份、允许的服务 ID、权限与有效期；信令端设备自证身份和所有者注册仅用于连接，不能取代 NAS 权限表。
5. 复连签名挑战确认设备私钥持有，信令验明方向、归属、期限和撤销状态；WebRTC SDP/DTLS 指纹与设备身份、会话、代次及协商内容绑定，确保不是第三方替换对端。数据通道打开后完成应用层认证，才发业务请求。

浏览器退出、清理站点数据或更换 origin 后，无法证明原身份时必须重新绑定，不能自动继承设备授权。Passkey、家庭多人授权可后续按安全评审扩展，不把它列为 V1 的必要依赖。

### 5.2 平台适配 API 约定（拟定）

| 接口 | 方向与用途 | 安全边界 |
| --- | --- | --- |
| `GET /`、静态资源路径 | Browser → Worker | 可加载无敏感信息的应用壳；不得公开家庭服务清单、真实 IP 或设备状态 |
| `POST /api/browser/challenges` | Browser → Worker | 有界短期 nonce、速率限制、仅已知部署 |
| `POST /api/browser/sessions` | Browser → Worker | 校验挑战签名与来源，签发短时浏览器信令会话 |
| `GET /api/browser/signals` WSS | Browser ↔ Worker | 同 origin、Origin 严格校验、使用短期 HttpOnly/Secure/SameSite 会话 Cookie；不把 Bearer 票据放在 URL |
| `POST /v1/challenges`、`POST /v1/sessions`、`GET /v1/signals` | NAS ↔ Worker | 保留原生签名及自定义请求头语义，路径可以由独立部署组织；不破坏远控原 API |
| 本地所有者操作 | CLI → NAS | 仅本地 Docker 管理人员可批准、拒绝、查看、撤销设备和服务；不设公网管理 API |
| DataChannel Session Auth、服务请求 | Browser ↔ NAS | 所有业务授权由 NAS 当前状态裁决，服务映射和真实数据不经 Worker |

浏览器 WSS Constructor 只有 URL/子协议等参数，不能依赖任意原生 HTTP 头，所以浏览器入口要采用同源、短时、安全 Cookie 的独立适配；会话 Cookie 仅用于信令，P2P 节点仍需认证。对有状态 HTTP 接口校验 Origin/CSRF，票据过期或撤销拒绝。新旧 API 双轨的公共签名/去重/邮箱约束在共享模块维护，原生路径兼容测试必须全绿才允许抽取。禁止浏览器直连已有公共 Worker 后自行扩大信令权限。

### 5.3 信令消息约束

沿用已有 envelope/消息类型语义：`invite`、`offer`、`answer`、`candidate`、`cancel`、`ack`（有必要时新增明确版本类型），每帧绑定部署空间、双方身份、会话 ID、随机消息 ID、代次、TTL，密文必须经对端验证。参考已有 PublicSignal 的单帧 ≤64 KiB、单设备最多 128 帧 / 1 MiB 待发密文、90 秒 TTL 等限制，V1 复制的是规则与测试，不复制算法。拒绝无界重试、重放、旧代次、越权目标、无效角色、超时和超限。DO 只存控制面最小元数据及有界密文，禁用含个人身份/凭证/业务内容的日志。

## 6. P2P 连接和恢复状态机

~~~mermaid
stateDiagram-v2
    [*] --> Unpaired
    Unpaired --> Authenticating: 所有者批准一次性邀请
    Authenticating --> Signaling: 信任校验成功
    Signaling --> Connecting: 有效 SDP 与 ICE
    Connecting --> Verifying: DataChannel ready
    Verifying --> Direct: 双端非 relay + 会话认证
    Verifying --> Failed: 候选不明/relay/身份失败
    Connecting --> Retrying: 连接超时或断开
    Direct --> Retrying: 网络变化/通道关闭
    Retrying --> Connecting: 次数与时限允许
    Retrying --> Failed: 超限
    Direct --> Closed: 撤销/退出/权益到期
    Failed --> Closed
    Closed --> [*]
~~~

### 6.1 路径选择

- 初始 `iceServers` 只包含已有允许的 `stun:stun.cloudflare.com:3478`，无 `turn:`/`turns:`，无 TURN key、凭据和中继策略开关；`iceTransportPolicy` 允许普通候选，不等待付费 relay。
- 在可用网络候选中让 ICE 按其规则选择可达路径；同网、跨网 IPv4/IPv6 均按实机结果核验。不假设某个 NAT 类型或 IPv6 总能直连。
- 浏览器使用 `RTCPeerConnection.getStats()` 检查选中候选对的成功/选中状态及本地/远端 candidateType；NAS 独立核对选中路径。两端均证实 `host`、`srflx`、`prflx` 等非 relay 路径方可显示直连并传输业务；只看到 WSS、ICE connected、DataChannel open 或缺少统计，不足以证明直连。
- 若路径统计暂不可用，短时等待并只允许必要的认证/探测帧；最终无法证明、发现 relay 或身份无效，不传业务数据、关闭或有限重试，给出明确失败原因。
- 初始建议协商超时 15 秒、最多 2 次重试、总时限 45 秒，指数退避带抖动；数值由 Phase 0 实测调整，必须有硬截止。记录阶段延迟及不含真实 IP/SDP 的原因摘要。
- Wi-Fi/5G 切换、iOS Safari 挂起、浏览器刷新/页面关闭以及 NAS 重启均可中断 WebRTC。返回页面重新认证、协商；旧代次/旧请求停止，重新检查授权，不默认重放有副作用操作。浏览器不是可靠常驻系统代理。
- Worker 临时断开时，已确认且未到期的直连在 NAS 当前本地授权仍有效、两端路径持续可核验时方可继续；禁止延长未知授权，不支持新的未认证连接。NAS 本地撤销必须立即断流，信令恢复后重新核对身份与会话。

### 6.2 V1 不存在自动降级路径

禁止有效或隐藏的 TURN 配置、Cloudflare HTTP 隧道业务路径、Worker 反向代理业务 API，以及任何第三方中继自动切换。连接失败只允许在既定策略内再次尝试直接候选、重新授权或提示用户更换网络。对未来中继仅记录版本化能力边界；若将来扩展，必须单独取得用户授权、账户用量可信核验和租约控制，并按 [远控方案](远程桌面方案.md) 的现有保护要求测试，不纳入 V1 实现和通过条件。

## 7. DataChannel 业务和局域网服务模型

### 7.1 通道及帧协议（拟定）

区分有序可靠的 `control`、`rpc`、`bulk` 数据通道或等价有界复用流。共享 SCTP 连接不等于拥有独立带宽，调度器须为控制帧留余量。控制帧版本化，应用层会话与一组请求 ID、代次、流 ID、序号和截止时间绑定；二进制帧发送前检查类型、方向、长度、状态、服务权限。所有实现通过黄金向量及畸形帧测试。

| 帧语义 | 用途 |
| --- | --- |
| `HELLO / AUTH / READY` | 通道绑定、协议版本和能力协商、会话认证；成功后才开放业务 |
| `SERVICE_LIST` | 返回当前设备可访问的服务 ID、显示名称及适配能力；不默认返回内网 IP/后台密码 |
| `REQUEST_OPEN` | 高熵请求 ID、服务 ID、允许的方法、规范化相对路径、允许的参数、截止时间 |
| `RESPONSE_HEAD` | 允许的状态码、内容类型、长度或有界流元数据 |
| `DATA / WINDOW_UPDATE` | 有界分片与接收窗口；按流、连接和总容器容量作背压 |
| `RESPONSE_END / ERROR / CANCEL` | 结束、错误、取消、校验摘要；超时、断线或撤销立即停止上游 |
| `PING / STATUS` | 活跃会话有界心跳和质量摘要；不把真实内网业务状态传给云端 |

初始设计：参考现有远控 `16 KiB` 总帧上限（包含头）、每会话同时最多 4 个请求、最多 2 个活跃 bulk 流、每流有限接收窗口；文件体积初始 ≤200 MiB。小 JSON/文本响应设单次解析上限（建议 256 KiB），超过时流式下载或拒绝。具体窗口、分片、总内存、超限错误和收放水位在 Phase 0/2 基准后锁定；不得在 JavaScript、Rust 和 Worker 之间用 Base64 转发文件、全量缓存 Body 或无界排队。下载不宣称支持 iOS Safari 任意大文件保存，由真机证明支持范围。

### 7.2 服务注册与授权

管理员通过 NAS 本地 CLI 配置固定上游和允许权限，而不是允许远端浏览器指定 URL。以下仅为拟定配置形状和本地示例，非当前可执行文件：

~~~toml
[[services]]
id = "nas-status"
display_name = "NAS 状态"
upstream = "https://192.168.1.10:443"
host = "nas.hhdks.com"
tls_server_name = "nas.hhdks.com"
allowed_methods = ["GET", "HEAD"]
allowed_path_prefixes = ["/api/status"]
adapter = "json-readonly"
enabled = true

[[services]]
id = "lan-test"
display_name = "Nginx 测试服务"
upstream = "http://192.168.1.10:8088"
host = "test.hhdks.com"
allowed_methods = ["GET", "HEAD"]
allowed_path_prefixes = ["/fixture/"]
adapter = "readonly"
enabled = true
~~~

上游示例既可为内网反代，也可为经授权的单一应用。真实 NAS 可能使用不同证书、域名或 IP；管理员需检查可达性及证书信任。HTTPS 校验不得通过全局关闭验证解决，私有证书仅接受明确且经用户授权的可信根/固定指纹方案，V1 不安装系统根证书。HTTP 示例限于隔离测试夹具；真实敏感业务优先 HTTPS。

- 服务权限粒度为 `device × service × operation/path × expiry`。默认禁用、只读；配置变化立即影响新请求，撤权取消在途流。V1 不含修改、删除、上传、命令执行、任意 socket。
- `path` 只能属于管理员允许的标准化路径，拒绝绝对 URL、authority、协议变形、路径穿越、编码歧义、Host 注入及任意 HTTP 头。固定 `Host` 与 HTTPS SNI 由本地映射决定，不接受远端覆盖。
- 严格阻止 SSRF：固定上游或解析后核对允许地址、绑定解析结果、限制端口与处理重定向（默认不跟随）；拒绝未批准的环回、链路本地、云元数据、Docker 管理、NAS 管理 API 和其他服务。仅确切被授权的 LAN 地址可访问，禁止泛化扫描整个网段。
- 不把门户认证 Cookie 发给家庭服务，不在 Worker、日志或浏览器脚本记录后台密码，不把不受信任的 HTML/JS 插入认证页面，不转发任意 `Set-Cookie`、重定向或敏感响应头。V1 不自动重用用户在现有 NAS Web 上登录的权限，第三方应用自身认证仍须明确处理。
- 同一 Service ID 的上游连接建立和读取超时、响应容量、并发、取消及撤权均由 NAS 执行；出站网络只能到批准的服务、配置的信令/STUN 和必要的 DNS（保留 DNS/TLS 连接验证）。

### 7.3 Web 客户端落地层次和可承诺体验

| 层次 | 实现内容 | V1 |
| --- | --- | --- |
| 原生 OneBoard Web 门户 | 安全 UI、绑定、设备状态、服务目录、只读 JSON/文本/图片或文件下载适配，真实请求经 DataChannel 到 NAS/Nginx | 必做 |
| 轻量兼容 HTTP-over-WebRTC | 对自有/明确支持的服务做请求响应适配、有限资源加载；原有 Nginx 业务配置不重写 | 必做一个可验证的只读服务适配，通用网页不承诺 |
| Service Worker 虚拟 HTTP origin | 拦截同源受控页面及资源请求，转交存活的网页控制上下文再经 RTC 返回；HTTPS/scope、生命周期、Cookie、CORS、CSP、WebSocket、流式下载各有差异 | 只做独立技术验证（可在 V1 后），不得凭 HTML 演示宣布兼容所有 NAS 网页 |
| 复杂现有网页/远程浏览器 | 按需隔离 Chromium 等浏览器实例后用 WebRTC 画面/输入实现交互，或逐应用开发适配 | 后续单独授权、资源评估与隔离 |
| 透明公网反代 | 普通浏览器直接加载既有完整站点、无需 OneBoard 页面，涉及公网可达或云流量转发 | 不属于 V1 免费直连 |

所以用户在外可以输入域名并在门户里完成经过支持的服务操作；不保证 Safari 原生导航到任意 `nas.hhdks.com` 就自动通过 P2P 加载原站。对于此前使用 Lucky + Nginx 的服务，先盘点实际登录、路径、WebSocket 和资源需求，选取一个安全、可测试、非管理高危的真实服务。不得把高危 NAS 管理、数据库或路由器后台公开作为首个验收夹具。

## 8. Cloudflare 免费部署方案

### 8.1 独立 Worker 的配置

Cloudflare Worker Static Assets 托管前端构建产物，不需要 NAS 公网端口，也不需要另购 Web 服务器。API 路径由 Worker 明确处理，未知 API 返回错误，不退回 SPA index。浏览器/Agent WSS 连接通过独立 SQLite-backed DO 管理，利用休眠 WebSocket；部署与 PublicSignal 使用不同名称、命名空间、所有者和密钥。

下面是**示意** `wrangler.jsonc`（绑定名、入口、版本和本地编译产物在正式开发后确定）。禁止把此模板直接部署到生产；开发期先使用专用免费测试 Worker。

~~~json
{
  "name": "oneboard-home-signal",
  "main": "./src/worker.mjs",
  "compatibility_date": "2026-12-24",
  "assets": {
    "directory": "../web/dist",
    "binding": "ASSETS",
    "not_found_handling": "single-page-application",
    "run_worker_first": ["/api/*", "/v1/*"]
  },
  "durable_objects": {
    "bindings": [
      { "name": "SIGNAL_HUB", "class_name": "SignalHub" }
    ]
  },
  "migrations": [
    { "tag": "v1", "new_sqlite_classes": ["SignalHub"] }
  ],
  "vars": {
    "RELAY_POLICY": "disabled"
  }
}
~~~

`RELAY_POLICY=disabled` 只是部署显式声明，必须同时在代码、测试、配置检查和运行时禁止 relay；不能通过传入未验环境变量或信令打开中继。没有 TURN key 或账单 API 密钥。真实域名及 Worker 环境名只在获得授权后配置；HTTP 页面与浏览器 WSS 不使用 Cookie 域跨站共享。依赖锁定，测试/生产环境分开，前端静态资源可先加载应用壳，家庭具体数据必须在 P2P 会话鉴权后获取。

### 8.2 免费额度与停用策略

以 2026-12-24 官方文档为方案核对时点，实际开通前重新查看账户套餐/限额、政策及使用量。Workers Free 与 Durable Objects 免费额度是账户/产品共享限制，不是每个家庭设备单独领取；既有远控公共服务可能也消耗同账户资源，应独立部署并评估余量。

| 服务 | 免费规则（核对时点） | V1 策略 |
| --- | --- | --- |
| Worker Static Assets | 静态资源请求免费且不限次数，存储无附加费；匹配 Worker 的动态请求另计 | 前端静态分发，Worker 优先只处理明确 API 路径 |
| Workers Free | 100,000 requests/day，10 ms CPU/request，128 MB memory，其他部署和请求限制 | 只做短身份与路由操作；限制请求体、签名速率、每设备/源地址/账户负载；免费超限提示服务暂不可用、不自动升级 |
| SQLite Durable Objects Free | 100,000 requests/day、13,000 GB-s/day；另有 SQLite 存储/行读写等配额 | 休眠 WSS、有界密文邮箱、TTL 和清理；测试实际的请求与活跃时间，未知余量不宣称可用 |
| 公共 STUN | 免费且不限使用量（按 Cloudflare 文档） | 仅地址发现和有限连接重试，不把它当业务代理 |
| WebRTC 业务数据 | 非 relay 路径不进入 Cloudflare 中继计费 | 双端证明直连，无业务 API 在 Worker 中存在 |
| TURN/其他产品 | Realtime TURN 有共享免费额度及超额收费、账户开通资格不确定 | V1 不开通、不请求凭证、不创建付费套餐、不消耗 TURN 免费额度 |
| 自有域名 | 注册/续期需付费，可先使用 Worker 免费子域名 | 先完成 P2P 真机验收，再由所有者决定是否购买和绑定 |

限流建议：有界设备/家庭规模（初始 1 NAS、最多 4 已绑定浏览器、同时最多 2 P2P 会话），按设备和源控制邀请/认证/重发预算，DO 按期限回收，信令按需连接，避免客户端持续轮询和频繁运行的 DO 心跳。NAS 常驻信令主动重连需退避及预算；仅在账户 Free 明确、剩余资源可用时进行实号验收。达到免费限制供应商可拒绝请求，V1 返回可恢复状态，不承诺无限可用。小流量实测重复连接时记录请求量、DO compute、存储增量以及旧远控未受影响的证据；不尝试耗尽额度、不升级账号、不绑定支付方式。

## 9. NAS Docker 部署与运维

### 9.1 配置与镜像约束

V1 只实现 Linux AMD64/ARM64，两种架构均须真实构建且至少一台 NAS 运行验证；其余架构能力另列未验项。镜像使用精简多阶段构建、非 root UID/GID、可重现锁定版本和 SHA、无公网管理端口、无特权模式、无 Docker Socket、默认 bridge 网络、按需开放且仅在明确授权的 LAN 管理范围内（首版用本地 CLI 避免监听管理端口）。NAS 宿主无需安装 OneBoard macOS App。

Compose **拟定**：

~~~yaml
services:
  oneboard-server:
    image: oneboard-server:0.1.0-local
    container_name: oneboard-server
    restart: unless-stopped
    user: "10001:10001"
    read_only: true
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    tmpfs:
      - /tmp:size=32m
    mem_limit: 256m
    volumes:
      - ./data:/app/data
    environment:
      TZ: Asia/Shanghai
      ONEBOARD_DATA_DIR: /app/data
      ONEBOARD_RELAY_POLICY: disabled
~~~

- 此镜像名为未来本地构建产物，**当前不存在，不可直接拉取**；容器路径、UID、健康检查和内存上限经 Phase 0/2 验证后再正式交付。启动前为本服务的数据目录设置所需最小权限，不改变其他 NAS 数据或现有 Nginx 权限。
- 只将本服务的 SQLite/密钥、授权与配置存放在独立 volume，最小权限持久化；不挂载整个 NAS 文件系统。如需某个目录下载，管理员单独授权只读目录并验证路径穿越防护。
- 默认不配置 `network_mode: host`、不映射公网端口。容器需能出站到 Cloudflare HTTPS/WSS、公共 STUN、必要 DNS 和已授权 Nginx 地址。若 bridge NAT 导致 ICE 失败，先以合成测试记录网络拓扑；任何 host 网络/防火墙/UPnP/DMZ/入站端口调整涉及外部暴露，必须另获明确授权后单独验证，V1 不自动开启。
- 初始化拟定通过 `docker exec oneboard-server oneboard-server init`；状态、服务列表、邀请生成、配对审批、撤销和配置校验通过本地 CLI（命令名实施时确认），不在 Worker 或公共网页暴露超级管理员操作。
- 更新前备份**本服务专属**数据库/配置/密钥并检查 schema 迁移可逆或提供兼容快照；更新失败按已验证镜像摘要回滚，保持现有信任与服务配置。停止容器应立即停止信令、ICE、数据通道及在途 HTTP，保留用户数据；删除/重置身份与配置必须由用户单独确认。

### 9.2 常驻资源纪律

参照[跨平台性能与资源管理规范](跨平台性能与资源管理规范.md)，对 NAS 单独建立测量基准，不能把桌面宿主空闲 0 MB 子进程指标直接套用在全天运行的服务上。V1 只在容器显式启用时常驻信令连接与轻量状态；无会话时不采集屏幕、不启动浏览器、不扫描文件、不保持业务上游连接，不在 UI 主线程执行同步 I/O。

初始工程目标（不是实测上限）：空闲 RSS ≤64 MiB，单/双会话轻量 API 负载 RSS ≤128 MiB，容器初始上限 256 MiB；单请求头/body/队列有上限，流式传输和背压保护总内存；可根据目标 NAS 性能修订，但不能放宽成无界缓存。CPU 以 NAS 目标机空闲/忙时真实样本校准；重复连接/断开 30 次、空闲 30 分钟、合成传输、取消和退出后必须检查 RSS、CPU、句柄、连接、数据库增长、临时文件和资源回收。浏览器若暂停或退出应收敛并释放流，不保持不可证明的后台信令会话。

## 10. 安全与隐私验收门禁

| 风险 | 必须防护 / 断言 |
| --- | --- |
| 公网入口被猜测 | 未绑定设备不能看到服务列表、设备详细信息或任何家庭流量；公网仅加载无敏感数据的应用壳 |
| 公共信令被滥用 | 身份挑战、所有者绑定、签名/加密 envelope、限流、重放/TTL/代次、每设备隔离、会话回收 |
| 恶意或替换的信令 | 端到端身份和 SDP/DTLS 指纹绑定，未认证的 DataChannel 不开放业务；NAS 最终按本地授权裁决 |
| 跨站 WSS/CSRF | 短期 HttpOnly 安全 Cookie、严格 origin、CSRF 验证、无 URL 票据、跨 origin 不继承身份 |
| 云端脚本被篡改 | 独立 Worker 最小发布权限、固定构建依赖、禁止任意外部脚本、强 CSP、安全响应头、版本与可复现构建审计；仍须信任网页源代码发布者，不承诺对恶意网页分发方绝对保密 |
| SSRF/越权访问 | 固定 service ID/上游、最小 ACL、受限路径和方法、固定 Host/SNI、重定向和 DNS rebinding 拒绝、无任意端口代理 |
| 第三方网页执行 | 不在门户 origin 运行未经信任的 HTML/JS；适配内容用受限渲染，复杂网页后续独立 origin/沙箱隔离 |
| 文件/数据外泄 | 用户明确批准的服务和目录；流式有界读、路径校验、取消回收，不传真实凭据/响应内容到信令/遥测 |
| 网络或授权不确定 | 关闭旧会话和代次、服务端立即停流；候选不明或过期/被撤销不传业务数据；不选择 relay |
| 费用意外 | 代码/配置/发布测试检查零 TURN、零中继、零付费 API 和无自动升级；免费额度不足时失败关闭 |

部署凭据、邀请、Cookie、私钥、SDP 原文、真实家庭 IP、真实用户文件和 HTTP Body 不进入源码、公开日志或测试报告；所用账户、域名、Cloudflare 部署和 NAS 网络权限均须由用户另行明确授权。V1 不执行 MITM、不安装证书、不访问 NAS 宿主系统密钥或剪贴板。

## 11. 开发分期与任务拆解

以下顺序必须以端到端证据为门禁，而不是先大规模搭建 UI 再验证网络。各阶段只有通过实际断言才可标完成。

| 阶段 | 任务 | 输出与继续条件 |
| --- | --- | --- |
| P0 · 技术预研 | 清点共享接口和信令契约；选择 Rust WebRTC 候选实现；独立合成 Linux 对端 + Safari datachannel，测试公/私 IPv4/IPv6、统计、分片、取消、密钥与浏览器 WSS 认证方案；评估 NAS Docker bridge | 两端生成同样的测试向量、无 TURN、可确认非 relay；真机蜂窝测试预研结论及失败范围，锁定依赖/协议边界，不能证明互通则暂停后续 |
| P1 · 基础工程 | 增加共享 LAN core 及 Agent/Web/Worker 工程；提取可共享信令模块保持兼容；独立 Worker 静态入口、浏览器认证、NAS 配对/撤销、资源状态与本地持久化 | 离线 Worker、Rust、浏览器测试通过；旧 PublicSignal 与远控内核回归无差异；没有实际中继或公开业务 API |
| P2 · 直连业务闭环 | ICE/STUN、可信 DataChannel、状态机、服务 ACL、最小 HTTP/API RPC、受控下载、流控/取消；接入隔离 Nginx 夹具与一个经授权的实际服务 | 浏览器只经 P2P 访问固定服务，双端非 relay 证据，回传内容 SHA-256 一致，断线/撤销/容量拒绝有效 |
| P3 · NAS 与域名验证 | AMD64/ARM64 容器、非 root、配置备份/升级、通过本地管理员注册和撤销；获批后独立 Workers Free 测试部署，使用 workers.dev 入口；真机 Wi-Fi 和 5G/不同运营商 | 实际容器运行、浏览器无需 App/VPN、跨网候选和业务断言、成本/无中继核对，失败网络记录 |
| P4 · 发布收口 | 依据兼容性矩阵明确 V1 服务能力，不把任意网页兼容列为已支持；完成文档、自动化测试清单、MCP 基线影响、资源基准、镜像版本与回滚；用户拥有域名后再绑定 | 只有全部 V1 门禁通过才发布；不影响已有 macOS 官方 App、远控插件或信令生产部署。未验平台和能力据实记录 |
| 后续（另立项） | 更多服务及写操作适配、受控网页/remote browser、文件大容量与续传、私有网络客户端、TURN/Tunnel 中继或容灾 | 要求新安全评审、用户批准与预算保护，不能借 V1 名义自动启用 |

### 11.1 P0 立即开工清单

1. 核对分支、保护当前改动，选取新的独立隔离测试目录及模拟身份，无真实账号、真实家用数据或生产环境。
2. 为 `oneboard-lan-core` 审查哪些现有 Rust 纯函数可由新增 crate 消费；先写通用输入、拒绝和黄金向量用例，必要时做非破坏性接口提取。
3. 建立浏览器原生 datachannel 最小页面和 Linux 原生 Rust 对端，先同网后通过免费信令/STUN 异网；两端使用合成随机数据及 SHA-256 校验、Selected Candidate Pair 统计。
4. 验证浏览器同源 WSS、签名挑战和独立的 NAS 所有者批准；不得用测试令牌绕过来源、授权或设备校验。
5. 记录候选类型、失败原因、握手阶段/首字节、CPU/RSS 与下载数据（不记录 IP 或密钥）；若无法充分确认直连、库不能兼容 iOS 或 ARM 构建失败，报告阻塞，由用户决定范围，不引入隐式 relay。

## 12. 测试组织与验收矩阵

遵守[测试组织与隔离](../开发与发布/开发流程.md#测试组织与隔离)。先设计可注入依赖、业务真实入口和断言；用单独测试身份、临时 SQLite、合成内容、隔离内网源站，禁止正式程序测试后门。新增业务实现时补齐[自动化覆盖清单](MCP全功能自动化覆盖清单.md)、动作清单与场景断言基线；OneBoard 用户 MCP 默认关闭，V1 不公开 NAS MCP 或测试控制 API，敏感操作仍经本地管理员审批。仅文档阶段不改测试清单，不标记任何通过。

| 编号 | 场景 | 通过条件 |
| --- | --- | --- |
| T01 | Rust 共享规则：版本、帧长度、边界、重放、TTL、代次、权限、路径 | 合法向量一致，畸形/未知/超限/重放均拒绝，无 panic/资源泄漏 |
| T02 | Worker 离线 DO、浏览器与原生认证、速率、过期清理 | 同源浏览器会话正常，跨源/无票据/过期/篡改/跨设备邮箱拒绝，不回传家庭业务数据 |
| T03 | 原 OneBoard PublicSignal、远控核心回归 | 现有配置和原生协议兼容，生产公共信令不被更改；既有定向测试核对结果 |
| T04 | 未绑定、拒绝配对、重复邀请、取消、重新绑定、重启 | 未经批准无服务；可信身份复连仍受最新授权，撤销后不可恢复旧会话 |
| T05 | 同网 Safari/Chrome → Linux 容器 | 浏览器未安装 App/VPN，双端所选候选均非 relay，认证和服务响应正确 |
| T06 | iPhone 关闭 Wi-Fi 使用蜂窝网络 → NAS Docker | 真实双端不同网络；所选候选及数据证据、首帧/首字节和 SHA 校验；至少一组真实成功样本才可声称工作 |
| T07 | 第二种运营商或不同 NAT/防火墙、IPv4/IPv6、多路候选 | 如成功须有非 relay 证据；失败能定位原因并有界停止；不把无法验证路径当成功 |
| T08 | NAT 限制、STUN 不可用、云端拒绝、免费额度耗尽的隔离模拟 | 限时失败、无 TURN/Tunnel/其他平台中继调用、不升级套餐、不发送任何 LAN Body |
| T09 | 网络切换、刷新、后台挂起、Wi-Fi 恢复、NAS 重启 | 正常清理并重新认证，旧代次/请求无效，未授权状态不继续流 |
| T10 | Lucky/Nginx 合成服务和经授权真实只读服务 | 固定 service ID、正确 Host/SNI、状态/类型/长度/摘要一致；拒绝任意 URL、跨路径、重定向、伪造 Host、SSRF 与高危目标 |
| T11 | 文件下载：短/中等合成文件、取消、断线、摘要、越界 | 分片及窗口正确，有限内存、校验一致；按 Safari 实测明确支持文件尺寸和下载保存方式 |
| T12 | 服务/设备撤销时存在活动流 | NAS 立即取消上游、清理通道；浏览器旧权限/票据/旧数据流均不再可用 |
| T13 | Worker/Docker 重启、连续连接、空闲耗电和资源回收 | 持久状态正确，内存不阶梯增长，任务/句柄/临时文件/DO 邮箱有界；出入站审计无中继流量 |
| T14 | Docker AMD64、ARM64 构建和目标 NAS 真机启动 | 仅核验实际结果；非 root，无默认公网端口、无 Docker Socket、无特权模式，配置备份及本服务回滚 |
| T15 | workers.dev 及已授权正式自有域名切换 | HTTPS 同源 API、WSS 路由、静态资源与独立认证；换 origin 重新绑定，家庭原 DNS/服务不受影响 |
| T16 | 费用/业务通道核对 | 代码配置不含 TURN 凭证、付费服务和业务代理；测试账户 Free 状态、信令请求/存储/DO 用量与两端非 relay 路径证据，无额外购买或收费开通 |
| T17 | 浏览器第三方兼容性矩阵 | 对支持的自有适配及真实服务逐项断言，不支持的 Cookie、WebSocket、任意网页等明确受限并安全失败，不隐式降级 |
| T18 | UI 与安全交互 | 首次批准、失败原因、直连证据状态、重连与撤销在真实手机浏览器验证；不在未认证页面显示家庭清单，只有实机检查才标通过 |

实施时按现有命令先验证共享规则和信令（以下是**拟执行**，不代表本次已运行）：

~~~bash
# 从仓库根目录；单独确认无其他同仓构建/测试运行
nice -n 10 cargo test --locked -j 4 --manifest-path CoreRust/Cargo.toml -p oneboard-remote
node --test Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/PublicSignal/service.test.mjs

# 新增 crate、Worker/Web 与容器后，根据真实测试入口补齐：
# oneboard-lan-core 单测、协议向量、独立信令测试、Web 前端测试、
# NAS 容器集成和浏览器互操作；不假定目前已经存在命令。
python3 script/check_action_catalog.py
python3 script/check_docs.py
~~~

实机验收报告仅记录源码/镜像版本、测试网络类型、两端非 relay 候选类型、会话状态、哈希/受控体积、吞吐/延迟、资源前后数据、用量及失败原因；不保存真实 IP、家庭服务私密数据或协商密文。记录反例和未覆盖场景，不能把模拟器、同网、浏览器探针或合成回环替代蜂窝跨网证据。

## 13. 发布、费用及用户决策清单

### 13.1 实施前待确认

- NAS 设备型号/系统、CPU 架构、Docker/Compose 版本、桥接网络可达性和实际资源预算。
- Lucky + Nginx 的本地服务入口、TLS 信任、家庭 DNS 机制、拟接入的真实只读服务与路径，及允许的管理员操作。
- Cloudflare 独立免费测试部署及账号授权、现有 PublicSignal 账户配额影响；不启用付费能力。
- 首次绑定方案及所有者恢复流程、Safari 真实设备和运营商网络样本。
- 正式域名注册状态及所有权；开发期用 workers.dev，验收后由用户决定是否购买。

### 13.2 交付物

- 独立版本化 Agent 镜像（AMD64/ARM64、实际构建与运行证据）；独立 Worker + Static Assets 发布产物；版本化源代码和协议。
- NAS Docker Compose 示例、无公网管理端口的安装/初始化/配对/服务映射/故障排查、配置备份及恢复文档。
- 浏览器域名入口、明确的直连与失败状态、受支持的服务清单。
- 测试报告、真实跨网连接证据、免费成本证据、资源记录、风险/未验范围及回滚说明。
- 原 OneBoard App、外部插件与生产信令稳定性不受影响，新增 Server 的发行策略不默认发布至既有 Mac 宿主或官方插件目录。未来如发布 Docker 镜像/Worker 需单独得到外部发布授权。

### 13.3 用户费用结论

仅在 Cloudflare Free 产品额度内、没有开启收费中继、直接连接成功时，服务端额外云资源费用预计为 0；需要承担已有 NAS 电力和宽带成本。专用域名购买及续期是可选独立成本。不能承诺全球直连成功、永远零费用或免费额度永不改变；超额/能力未知采用拒绝/暂不可用，而非转成付费模式。

## 14. 参考资料

项目内部：

- [远程桌面架构与开发交接](远程桌面技术方案与开发交接.md)
- [远程桌面方案](远程桌面方案.md)、[真机验收清单](远程桌面开发与真机验收清单.md)
- [跨平台性能与资源管理规范](跨平台性能与资源管理规范.md)、[开发流程](../开发与发布/开发流程.md)
- [公共信令 Worker](../../Plugins/com.oneboard.plugin.remote-desktop/Cloudflare/PublicSignal/README.md)、[共享 Rust 内核](../../CoreRust/crates/oneboard-remote/README.md)

官方资料（额度及产品细节在实际实施/发布前重新核实）：

- [WebRTC peer connections 与 ICE/STUN/TURN](https://webrtc.org/getting-started/peer-connections)
- [MDN WebRTC DataChannel（DTLS 与数据通道）](https://developer.mozilla.org/en-US/docs/Web/API/WebRTC_API/Using_data_channels)
- [MDN WebSocket constructor（浏览器握手能力）](https://developer.mozilla.org/en-US/docs/Web/API/WebSocket/WebSocket)
- [MDN WebRTC getStats](https://developer.mozilla.org/en-US/docs/Web/API/RTCPeerConnection/getStats)
- [MDN RTCIceCandidatePairStats](https://developer.mozilla.org/en-US/docs/Web/API/RTCIceCandidatePairStats)
- [MDN Service Worker fetch](https://developer.mozilla.org/en-US/docs/Web/API/ServiceWorkerGlobalScope/fetch_event)
- [Cloudflare Worker Static Assets 与收费](https://developers.cloudflare.com/workers/static-assets/billing-and-limitations/)
- [Cloudflare Worker 静态资源路由](https://developers.cloudflare.com/workers/static-assets/)
- [Cloudflare Worker Custom Domains](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/)
- [Cloudflare Workers 资源限制](https://developers.cloudflare.com/workers/platform/limits/)
- [Cloudflare Durable Objects 免费额度](https://developers.cloudflare.com/durable-objects/platform/pricing/)
- [Cloudflare 公共 STUN / TURN FAQ](https://developers.cloudflare.com/realtime/turn/faq/)
- [Lucky Web 服务模块](https://wanji001.lucky666.cn/docs/modules/web/)

[返回架构与技术索引](README.md)

