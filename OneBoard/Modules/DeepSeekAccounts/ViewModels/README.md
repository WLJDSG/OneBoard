# DeepSeekAccounts · ViewModels

账号增删改排序、额度刷新与 AIModels 导入的页面状态。

目录仅一个文件：[DeepSeekAccountViewModel.swift](DeepSeekAccountViewModel.swift) — 维护账号列表、正在刷新的 ID 与提示信息；新增或改 Key 时先写凭据库再落档案，删除时同步清理 Key，并支持拖拽排序；从 AIModels 识别 DeepSeek Key 并去重导入，后台批量刷新余额，单个账号失败只写入 `statusError`。
导入只读取 baseURL 指向 `api.deepseek.com` 或额度接口标记为 DeepSeek 的供应商。

[返回 DeepSeekAccounts](../README.md) · [工程结构](../../README.md)
