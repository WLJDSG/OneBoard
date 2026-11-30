# WorkBuddyAccounts · WorkBuddy 账号

管理 WorkBuddy 账号资料、账号注册表与登录凭据，并提供每日签到、额度查询和设置页。

账号通过官方网页授权登录，资料与签到/额度快照保存在本地注册表，凭证写入 OneBoard SQLite（不使用 Keychain）；开启自动签到后按日领取积分，手动操作会给出明确结果。

## 阅读入口

- [WorkBuddyAccountService.swift](Services/WorkBuddyAccountService.swift)
- [WorkBuddyAccountViewModel.swift](ViewModels/WorkBuddyAccountViewModel.swift)
- [WorkBuddyAccountSettingsView.swift](Views/WorkBuddyAccountSettingsView.swift)

## 代码归属

网络协议、注册表与凭证在 Services；页面状态、自动签到循环与 Toast 在 ViewModel。切换当前账号会关闭并重启本机 WorkBuddy 客户端。设置页复用通用账号模板，分层目录按 `Models`、`Services`、`ViewModels`、`Views` 划分。

[返回模块导航](../README.md) · [工程结构](../../README.md)
