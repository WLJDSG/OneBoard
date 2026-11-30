# CodexAccounts · Models

Codex 账号档案、凭据身份与额度窗口的表示。

目录三个文件：[CodexAccountProfile.swift](CodexAccountProfile.swift) 定义档案（标题、邮箱、`account_id`、工作区、套餐、状态快照）及 `CodexAccountError`、额度窗口快照与切换结果；[CodexCredentialIdentity.swift](CodexCredentialIdentity.swift) 从 `auth.json` 的 access/id token 解析邮箱与工作区，指出同一邮箱可属不同工作区；[QuotaWindowDuration.swift](QuotaWindowDuration.swift) 把额度窗口分钟数格式化为中英文小时/天数文案。
凭据身份只做解析，写入 `auth.json` 由 Services 完成。

[返回 CodexAccounts](../README.md) · [工程结构](../../README.md)
