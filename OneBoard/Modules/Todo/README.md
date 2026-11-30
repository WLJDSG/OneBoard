# Todo · 待办

维护任务、截止时间、优先级、提醒与历史；主要界面已并入统一「日程」面板，待办数据与提醒独立保留。

## 阅读入口

- [TodoRepository.swift](Services/TodoRepository.swift)
- [TodoReminderService.swift](Services/TodoReminderService.swift)

## 代码归属

日历读取同一任务快照；持久化与提醒在服务层，浮窗时序在 WindowManagement。

提醒遵循保存的通知开关；关闭时只移除待办通知，重新开启且获得通知权限后恢复未完成任务的未来截止提醒。任务完成、删除或清除截止时间后，在数据库写入成功时取消对应提醒；配置同步沿用应用现有的刷新入口。

- `Models/`：数据结构与业务状态。
- `Services/`：执行、存储与外部接口。
- `ViewModels/`：页面状态和操作协调。
- `Views/`：界面与交互展示。
- `WindowManagement/`：原生窗口生命周期。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[文件与待办](../../../docs/工程约束/文件与待办.md)。
