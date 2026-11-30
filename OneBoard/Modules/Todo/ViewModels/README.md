# Todo · ViewModels

协调待办列表、搜索、完成态变化与历史统计，向视图暴露可观察状态。

[TodoListViewModel.swift](TodoListViewModel.swift) 是共享主状态：加载进行中与已过期任务、搜索、完成与撤销、排序、系统提醒事项同步，并维护浮窗所需的手动添加请求；[TodoHistoryViewModel.swift](TodoHistoryViewModel.swift) 负责近 30 天完成量、来源应用统计与完成率。

两个类均标注 `@MainActor`；数据读写、提醒调度与系统同步交由 Services，不直接操作数据库或通知中心。

[返回 Todo](../README.md) · [工程结构](../../../README.md)
