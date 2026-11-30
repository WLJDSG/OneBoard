# GeminiAccounts · ViewModels

Gemini 账号列表、切换、授权与额度刷新的页面状态。

目录仅一个文件：[GeminiAccountViewModel.swift](GeminiAccountViewModel.swift) — 维护账号列表、当前账号、授权链接与各账号刷新状态；协调 OAuth 添加、本机 CLI 导入、重命名与排序、切换并重写本机凭据，以及 Antigravity CLI 的安装、登录、重新登录和额度刷新，后台循环刷新失败只记录到账号的 `statusError`。
Antigravity CLI 安装或登录进行中会禁用添加按钮。

[返回 GeminiAccounts](../README.md) · [工程结构](../../README.md)
