# Tests · Gateway

网关模块回归：网络方案解析、Helper 能力/提权、切换命令与视图模型授权。

## 文件
- [GatewayCapabilityTests.swift](GatewayCapabilityTests.swift) — OneBoard Helper 路径、旧 Helper 无白名单同步、白名单排序去重、安装与初始白名单只需一次授权、卸载移除 Helper/sudoers/白名单。
- [GatewayProfileEditorViewModelTests.swift](GatewayProfileEditorViewModelTests.swift) — 多 DNS 服务器解析；纯 DNS 方案无需网关。
- [GatewayProfileTests.swift](GatewayProfileTests.swift) — 默认方案对应家庭网关、DNS 逗号/空白/换行解析、纯 DNS 与网关+DNS 校验、按网关查找活跃方案。
- [GatewaySwitcherTests.swift](GatewaySwitcherTests.swift) — 面板紧凑尺寸、默认路由/硬件端口与网络信息解析、网关+DNS 使用手动路由、纯 DNS 不改默认路由、Helper 拒绝不回落密码提示、缺失 Helper 要求安装。
- [GatewayTestDoubles.swift](GatewayTestDoubles.swift) — 记录命令的 `GatewayCommandRunning` 测试替身。
- [GatewayViewModelAuthorizationTests.swift](GatewayViewModelAuthorizationTests.swift) — 切换请求设备所有者认证；缺失 Helper 先安装再指纹切换；取消安装不认证不切换。

[返回 Tests](../../README.md)
