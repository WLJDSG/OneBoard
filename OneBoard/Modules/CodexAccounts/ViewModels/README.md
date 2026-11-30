# CodexAccounts · ViewModels

Codex 账号列表、切换与授权的页面状态。

目录两个文件：[CodexAccountViewModel.swift](CodexAccountViewModel.swift) 驱动账号列表、当前/待切换账号、Codex 运行与凭据状态、授权链接和后台额度刷新，处理授权、重命名、排序、删除与切换请求；[CodexAccountEditorViewModel.swift](CodexAccountEditorViewModel.swift) 只承载账号名称编辑与空值校验。
共享实例启用自动额度刷新，切换与授权期间的提示都经 `statusMessage` 暴露。

[返回 CodexAccounts](../README.md) · [工程结构](../../README.md)
