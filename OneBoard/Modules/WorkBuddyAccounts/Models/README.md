# WorkBuddyAccounts · Models

定义 WorkBuddy 账号资料、签到状态、额度快照、登录凭证和模块错误。

[WorkBuddyAccountProfile.swift](WorkBuddyAccountProfile.swift) 中的 `WorkBuddyAccountProfile` 保存身份、套餐、签到与额度快照；`WorkBuddyQuotaPackage`/`WorkBuddyQuotaSnapshot` 提供剩余百分比、订阅包筛选与固定积分汇总，`WorkBuddyCredential` 保存 token、刷新令牌和服务地址。账号、额度与凭证结构均为 `Codable`/`Sendable` 值类型，额度百分比等派生值在模型内计算，便于设置页直接展示；错误枚举统一提供本地化描述。

账号资料不内嵌凭证，凭证单独由 Vault 按账号 ID 读写。

[返回 WorkBuddyAccounts](../README.md) · [工程结构](../../../README.md)
