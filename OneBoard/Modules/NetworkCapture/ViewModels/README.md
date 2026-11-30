# NetworkCapture · ViewModels

集中抓包工作台的状态机、筛选与选择、批量重放、AI 分析和编码交付，是视图与 Services 之间的唯一协调层。

- [CaptureViewModel.swift](CaptureViewModel.swift) — 维护启动/证书/运行/暂停状态和事件批处理；管理会话、收藏、筛选排序、重放与对比、规则、AI 请求及工作区快照。

所有状态由 `@MainActor` 保证在主线程更新；引擎事件先合批再发布到列表，取消或切换工作区时丢弃尚未完成的后续步骤。

[返回 NetworkCapture](../README.md) · [工程结构](../../README.md)
