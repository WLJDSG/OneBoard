# com.oneboard.plugin.todo · 待办

从 OneBoard 抽离的待办事项原生 `.bundle` 插件，提供待办面板、历史统计、到期提醒通知与 Apple 提醒事项双向同步。

- `manifest.json`：v2 插件清单（`kind: nativeBundle`，`entry: Todo.bundle`）。
- `Info.plist`：`NSPrincipalClass = OneBoardTodoPluginEntry`。
- `build.sh`：编译并签名 `Todo.bundle`。
- [Sources](Sources/README.md) — 插件源码、SQLite 仓储与自托管入口。
- [Tests](Tests/README.md) — 单元测试。

[返回 Plugins](../README.md)
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
