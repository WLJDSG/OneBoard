# DeepSeekAccounts · Models

DeepSeek 账号档案与余额快照的数据结构。

目录仅一个文件：[DeepSeekAccountProfile.swift](DeepSeekAccountProfile.swift) — `DeepSeekAccountProfile` 保存标题、掩码 Key、创建/更新时间、余额快照与错误；`DeepSeekBalanceInfo` 按币种记录总额、赠送与充值余额并格式化货币符号，`DeepSeekBalanceSnapshot` 附带可用状态与拉取时间；`mask(apiKey:)` 只暴露首尾字符。
余额原始字符串按接口返回保留，展示时才经 `formatted(_:)` 转成货币文本。

[返回 DeepSeekAccounts](../README.md) · [工程结构](../../README.md)
