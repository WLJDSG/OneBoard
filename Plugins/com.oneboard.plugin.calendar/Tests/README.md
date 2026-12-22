# Tests

日历插件测试。

- `CalendarWeatherTests.swift` — 验证在线目录、离线缓存、模拟定位匹配、旧城市迁移、常用地点切换、跨年骨架日期、重开面板首帧缓存和联网 7 天预报，单独与 CalendarWeather.swift、CalendarWeatherLocation.swift、ResourceManager.swift 和 liboneboard_weather.a 编译执行。用 `bash weather-cargo.sh build /绝对路径/liboneboard_weather.a` 在插件根目录导出与发布构建一致的静态库。
- `CalendarMonthScrollTests.swift` — 月历滚动。
- `CalendarRecurrenceTests.swift` — 重复日程。
- `CalendarTodoBadgeTests.swift` — 待办角标。
- `MenuCalendarInteractionTests.swift` — 菜单与日历交互。

[返回插件目录](../README.md)
- `CalendarHolidayTests.swift` 在隔离偏好和离屏窗口中，用同一个月格面板验证年度数据恢复、纠错、缓存、时区和失败响应，运行 [test_calendar_holidays.py](../../../script/tests/test_calendar_holidays.py)。
