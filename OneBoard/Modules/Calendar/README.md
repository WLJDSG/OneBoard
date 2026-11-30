# Calendar · 日历

展示统一「日程」面板：月历、农历及节假日、倒数日，以及按日期聚合的待办。

## 阅读入口

- [CalendarPanelView.swift](Views/CalendarPanelView.swift) — 单页日程面板，不再区分日历/待办 tab
- [CalendarTodoSnapshot.swift](Models/CalendarTodoSnapshot.swift)

## 代码归属

复用 Todo 数据，不维护第二套待办存储；日历浮窗生命周期在 WindowManagement。

- `Models/`：数据结构与业务状态。
- `Views/`：界面与交互展示。
- `WindowManagement/`：原生窗口生命周期。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[菜单栏与状态面板](../../../docs/工程约束/菜单栏与状态面板.md)。
