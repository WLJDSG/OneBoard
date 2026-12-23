# 个人邀请服务配置

本目录提供 macOS 15 的 Cloudflare 授权、订阅读取与邀请模板部署适配，供配置窗口按需调用。未配置 OAuth 客户端时保持离线。

- [CloudflareOAuth.swift](CloudflareOAuth.swift) 创建一次性 PKCE S256 请求，使用系统认证会话并检查回调来源、路径、状态、取消和超时。
- [CloudflareProvisioner.swift](CloudflareProvisioner.swift) 管理一次配置流程，检查部署许可、限制并发，完成或离开配置窗口时清除内存授权。
- [CloudflareTransport.swift](CloudflareTransport.swift) 请求账户列表、已存在的 workers.dev 子域和订阅，按授权创建邀请服务，禁止重定向、Cookies 和本地缓存。
- [InvitationPackage.swift](InvitationPackage.swift) 在后台核对固定的脚本文件和 SHA-256 摘要，生成带所有者绑定的 SQLite 迁移与邀请模板。中继始终关闭。
- [PersonalServiceStore.swift](PersonalServiceStore.swift) 在本机钥匙串保存部署的账户、签名公钥标识、版本和地址（支持 OAuth 自动部署及 `manual: true` 自部署个人 Worker 绑定与解除绑定），拒绝跨账户混用及覆盖已有绑定。
- [PersonalServiceDevices.swift](PersonalServiceDevices.swift) 校验本机保存的公钥和配对关系，登记单台设备或在用户确认后请求云侧撤权。收到撤权回执后再移除本机记录。
- [PersonalServiceView.swift](PersonalServiceView.swift) 在被控 Mac 上提供登录、账户核验、部署确认、免 OAuth 手动绑定自部署 Worker、解除绑定和单台已配对设备授权（支持首次配对会话内同步）。缺少配置时说明当前可用范围及中继开通条件。
- [check.sh](check.sh) 生成临时本地用例，验证回调替换、模板校验、未配置与未授权分支。执行 `bash Plugins/com.oneboard.plugin.remote-desktop/Engine/Provision/check.sh`，不需要真实账户。

## 受信配置

1. 开发者预先[注册公开 OAuth 客户端](https://developers.cloudflare.com/fundamentals/oauth/create-an-oauth-client/)，核验域名、应用签名与 [HTTPS 回调](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession/callback/https%28host%3Apath%3A%29)所需的关联域。按批准的 [OAuth 权限](https://developers.cloudflare.com/api/iam/oauth-scopes/methods/list/)填写范围，禁止离线续期和客户端密钥。当前源码没有可直接使用的客户端 ID。
2. 用 [stage.mjs](../../Cloudflare/stage.mjs) 的 `--invitation-only` 模式生成邀请资源。将构建时得到的 `template.sha256` 和客户端配置固定在已签名程序中。运行时不得从可替换目录读取摘要作为信任依据。
3. 传入受信的 `CloudflareOAuthConfiguration`，调用 `authorize(from:)` 让用户在系统浏览器登录并选择实际账户。令牌仅在内存保留，最长十分钟，提前关闭窗口需调用 `disconnect()`。此操作结束本地会话，云端应用授权仍由用户在 Cloudflare 管理。
4. `inspect(account:)` 只读检查。空订阅、明确未激活或付款要求会阻止开通。列表无匹配项、权限不足或缺少完整用量时无法确认中继资格。即使找到活动订阅也不能证明免费、可用或到额自动停止。
5. 只有用户明确认可在该账户新建邀请服务和脚本权限后，才可调用 `deployInvitations(account:template:ownerDeviceID:ownerPublicKey:approved:)`。必须已有 workers.dev 子域。仅创建按账户命名的新服务，发现冲突停止。失败可能留有部分资源，需核对后再处理。返回地址表示版本探测通过，另需 [WorkerMailbox](../Cloud/WorkerMailbox.swift) 挑战认证和真实设备互验。

签名引擎的 `Info.plist` 需配置 `OneBoardCloudflareClientID`、`OneBoardCloudflareCallback`、`OneBoardCloudflareScopes`（字符串数组）和 `OneBoardCloudflareTemplateSHA256`，邀请资源放在 `Contents/Resources/WorkerInvitation/`。部署后先验证所有者设备挑战，再将服务绑定写入本机钥匙串。为已连接的配对设备逐台确认公钥，远端设备 ID 取 Ed25519 原始公钥 SHA-256 的前 16 字节小写十六进制。通过当前连接发送地址，接收方仍需确认。

本模块不会开通订阅、绑定付款方式、申请 TURN 密钥或更新其他服务。线上应用注册、授权范围、部署和回调依赖尚需独立验收。
