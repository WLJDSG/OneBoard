# Tests · Calendar

日历模块回归：月历滚动、待办角标计数与菜单栏日历交互。

## 文件
- [CalendarMonthScrollTests.swift](CalendarMonthScrollTests.swift) — 滚轮每格只翻一个月；触控板每次手势只翻一次并忽略惯性。
- [CalendarTodoBadgeTests.swift](CalendarTodoBadgeTests.swift) — 角标隐藏 0、超过 99 截断；按本地截止日计数并区分未排期；搜索不替代计数、完成后刷新；按需渲染深浅色。
- [MenuCalendarInteractionTests.swift](MenuCalendarInteractionTests.swift) — 禁用状态图标时保留其他锚点并清理禁用锚点；悬停跨过图钉与点击抑制；日历无边框且二次点击关闭。
- [CalendarRecurrenceTests.swift](CalendarRecurrenceTests.swift) — 旧倒数日无重复字段仍可解码；重复频率与倒数日编码往返一致。

[返回 Tests](../../README.md)
