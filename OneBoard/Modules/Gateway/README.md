# Gateway · 网关与网络配置

保存网络方案、检查网络状态，通过受控 Helper 切换网关与 DNS。

## 阅读入口

- [GatewayService.swift](Services/GatewayService.swift)
- [OneBoardGatewayHelper.swift](Services/OneBoardGatewayHelper.swift)

## 代码归属

特权操作集中在 Helper 协议及身份校验边界，不在界面层拼接管理员命令。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[权限与备份](../../../docs/工程约束/权限与备份.md)。
