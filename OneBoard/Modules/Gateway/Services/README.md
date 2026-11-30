# Gateway · Services

网络状态采集、方案存储、网关切换与特权 Helper 管理。

- [GatewayCommandRunner.swift](GatewayCommandRunner.swift) — 用 `Process` 执行系统命令并返回 stdout、stderr 与退出码。
- [GatewayProfileStore.swift](GatewayProfileStore.swift) — 在 UserDefaults 中持久化方案数组。
- [GatewayRouteParser.swift](GatewayRouteParser.swift) — 解析 `route -n get default` 与 `networksetup` 输出。
- [GatewayService.swift](GatewayService.swift) — `GatewayServicing` 门面：快照、切换、Helper 状态、白名单同步及安装/卸载。
- [GatewayShellQuoting.swift](GatewayShellQuoting.swift) — 生成 AppleScript 与 shell 的单双引号安全转义。
- [GatewaySwitcher.swift](GatewaySwitcher.swift) — 通过 `networksetup` 切换默认网关与 DNS。
- [NetworkInspector.swift](NetworkInspector.swift) — 采集路由与网络服务信息，组装 `NetworkSnapshot`。
- [OneBoardGatewayHelper.swift](OneBoardGatewayHelper.swift) — 安装版本化 Helper、sudoers 与允许 IP 白名单到固定路径。

[返回 Gateway](../README.md) · [工程结构](../../README.md)
