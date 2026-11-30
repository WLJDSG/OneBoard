# DeepSeekAccounts · DeepSeek 账号

管理 DeepSeek API Key 账号：档案与掩码 Key、余额查询、排序，以及从 AIModels 导入已有 Key。DeepSeek 官方仅支持 API Key，本模块不做 OAuth，也没有客户端凭据切换。

## 阅读入口

- [DeepSeekAccountServices.swift](Services/DeepSeekAccountServices.swift)
- [DeepSeekAccountViewModel.swift](ViewModels/DeepSeekAccountViewModel.swift)
- [DeepSeekAccountSettingsView.swift](Views/DeepSeekAccountSettingsView.swift)

## 代码归属

Key 只存 OneBoard SQLite 私有库（`deepseek_account_api_key`），不接入 macOS Keychain；余额经 `api.deepseek.com/user/balance` 只读查询，仅作展示。AIModels 拥有供应商连接与 Key，本模块按 baseURL/额度接口识别 DeepSeek 供应商后导入，重复 Key 跳过。

- `Models/` 账号档案与币种余额快照；`Services/` SQLite 凭据库、档案存储与余额请求；`ViewModels/` 增删改排序、后台刷新与导入协调；`Views/` 设置页与新增/编辑弹窗。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[账号模型与工具](../../../docs/工程约束/账号模型与工具.md)。
