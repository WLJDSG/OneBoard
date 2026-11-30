# Gateway · ViewModels

网关设置页与快速切换面板的页面状态。

目录两个文件：[GatewayViewModel.swift](GatewayViewModel.swift) 维护网络快照轮询、方案增删改、切换中状态、Helper 安装状态与白名单同步，并把错误转成可展示文案；[GatewayProfileEditorViewModel.swift](GatewayProfileEditorViewModel.swift) 承载新增/编辑表单的字段、DNS 文本解析与保存前校验。
网络状态默认每 5 秒轮询，离开页面时停止。

[返回 Gateway](../README.md) · [工程结构](../../README.md)
