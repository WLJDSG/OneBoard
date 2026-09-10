# AIModels · 模型与供应商

管理供应商连接、模型目录、客户端配置切换、Claude 官方账号、代理运行及本地用量。

## 阅读入口

- [AIModelSettingsView.swift](Views/AIModelSettingsView.swift)
- [AIModelConfigurationWriter.swift](Services/AIModelConfigurationWriter.swift)

- [ProxyRuntime：Rust 代理与构建说明](ProxyRuntime/README.md)

## 代码归属

Codex 官方账号由 CodexAccounts 管理；工具执行由 TextTools 和 Screenshot 发起。客户端配置写入集中在服务层。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[账号模型与工具](../../../docs/工程约束/账号模型与工具.md)。
