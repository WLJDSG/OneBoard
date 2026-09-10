# CodexAccounts · Codex 账号

负责官方 OAuth、账号身份、凭据、额度、客户端账号切换及隔离文本调用。

## 阅读入口

- [CodexAccountService.swift](Services/CodexAccountService.swift)
- [CodexTextBridge.swift](Services/CodexTextBridge.swift)

## 代码归属

按邮箱和工作区区分账号；供应商 API Key 配置属于 AIModels。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[账号模型与工具](../../../docs/工程约束/账号模型与工具.md)。
