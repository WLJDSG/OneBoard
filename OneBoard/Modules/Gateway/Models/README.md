# Gateway · Models

网络方案与当前网络快照的数据结构。

目录两个文件：[GatewayProfile.swift](GatewayProfile.swift) 定义方案（标题、`gatewayAndDNS`/`dnsOnly` 切换模式、网关、DNS 列表、说明、可选图标）并提供校验与 `GatewayError`；[NetworkSnapshot.swift](NetworkSnapshot.swift) 记录默认网关、接口、网络服务名、本机 IPv4/掩码、DNS 与采集时间，用于展示与切换前后核对。
`GatewayProfile` 的图标从 `selectableSymbols` 选取，空值回退 `wifi.router`。

[返回 Gateway](../README.md) · [工程结构](../../README.md)
