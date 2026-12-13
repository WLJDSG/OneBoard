# com.oneboard.plugin.calendar · 日历

从 OneBoard 抽离的日历原生 `.bundle` 插件，提供菜单栏日历、农历与节假日、倒数日与系统日历同步。

- `manifest.json`：v2 插件清单（`kind: nativeBundle`，`entry: Calendar.bundle`）。
- `Info.plist`：`NSPrincipalClass = OneBoardCalendarPluginEntry`。
- `build.sh`：编译内嵌 `LunarSwift` 模块并签名 `Calendar.bundle`。
- `Vendor/LunarSwift/`：保留上游 LICENSE 的 `LunarSwift` 纯 Swift 源码。
- [Sources](Sources/README.md) — 插件源码与菜单栏日历自托管入口。
- [Tests](Tests/README.md) — 单元测试。

[返回 Plugins](../README.md)
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
