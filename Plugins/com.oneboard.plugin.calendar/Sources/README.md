# Sources

日历插件源码：

- `CalendarPluginEntry.swift` — 原生插件入口、日历菜单栏 `NSStatusItem` 与设置插槽自托管。
- `CalendarPluginSupport.swift` — 本地化、常量、跨插件待办查询代理与日历设置视图。
- `HolidayStore.swift` — 按年合并请求、校验快照、原子缓存和发布面板更新。
- `ChineseCalendarInfo.swift` — 缓存基础历法，按本地公历日期叠加年度角标和节日名。
- `CalendarWeather.swift` — 城市偏好、按需联网、共享天气内核桥接与缓存。
- `CalendarWeatherView.swift` — 天气卡片、月历天气标记和逐小时详情。
- `CalendarWeatherLocation.swift` — 按需请求单次定位，处理权限、超时与取消。
- `CalendarWeatherPlaces.swift` — 常用地点、定位入口与国家、地区和城市联动选择。
- `WeatherAutomationService.swift` — 窗口无关的异步天气自动化服务（不透明 `cityRef`、并发合并、本地日历日期与位置许可边界）。
- `CalendarAutomationService.swift` — 节假日、倒计时、EventKit 日程读取与幂等全天事件创建自动化服务。
- `CalendarGrid.swift`、`CalendarPanelView.swift`、`CalendarPanelWindowManager.swift`、`CalendarMonthScrollView.swift`、`CalendarRecurrence.swift`、`CalendarTodoBadge.swift`、`CalendarTodoSnapshot.swift`、`AppleCalendarSyncService.swift` — 日历业务模型、服务与面板视图。

[返回插件目录](../README.md)