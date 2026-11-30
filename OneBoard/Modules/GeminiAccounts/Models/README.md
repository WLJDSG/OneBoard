# GeminiAccounts · Models

Gemini/Cloud Code Assist 账号档案、额度分桶与 OAuth 凭据结构。

目录仅一个文件：[GeminiAccountProfile.swift](GeminiAccountProfile.swift) — 定义 `GeminiQuotaBucketSnapshot`（模型、token 类型、剩余百分比、重置时间）、`GeminiAccountStatusSnapshot`（套餐、项目、额度与警告）、`GeminiAccountProfile`（邮箱、标题、项目 ID、状态、Antigravity 隔离目录）、`GeminiOAuthCredential` 与 `GeminiAccountError`。
`primaryDisplayTitle` 在标题仍是占位名时优先显示真实邮箱。

[返回 GeminiAccounts](../README.md) · [工程结构](../../README.md)
