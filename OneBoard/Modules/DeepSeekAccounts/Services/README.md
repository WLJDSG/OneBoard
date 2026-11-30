# DeepSeekAccounts · Services

SQLite 凭据库、账号档案存储与余额接口。

目录仅一个文件：[DeepSeekAccountServices.swift](DeepSeekAccountServices.swift) — `DeepSeekCredentialVaulting`/`SQLiteDeepSeekCredentialVault` 把 API Key 写入私有数据命名空间 `deepseek_account_api_key`；`DeepSeekAccountStore` 在私有库或 UserDefaults 间持久化档案数组；`DeepSeekBalanceProviding`/`DeepSeekBalanceService` 请求 `https://api.deepseek.com/user/balance` 并解析多币种余额。
余额请求带 `Authorization: Bearer`，超时 15 秒，错误信息会抹掉 Key。

[返回 DeepSeekAccounts](../README.md) · [工程结构](../../README.md)
