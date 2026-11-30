# WorkBuddyAccounts · ViewModels

维护账号列表、当前账号、登录状态、签到/额度刷新与自动签到循环。

[WorkBuddyAccountViewModel.swift](WorkBuddyAccountViewModel.swift) 标注 `@MainActor`，通过注入的 Service 完成网页登录、导入、改名、删除、排序、切换、单账号或全部签到；持有每日自动签到任务、设备登录取消句柄和 Toast，仅向设置页暴露状态与操作；自动签到任务在 `cancel()`/`reset()` 时停止。

网页登录使用独立取消令牌，取消不会中断其他账号的额度刷新或签到。

[返回 WorkBuddyAccounts](../README.md) · [工程结构](../../../README.md)
