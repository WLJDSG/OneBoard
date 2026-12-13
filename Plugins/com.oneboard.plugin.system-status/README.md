# com.oneboard.plugin.system-status · Mac 状态

从 OneBoard 抽离的 Mac 状态监控原生 `.bundle` 插件，提供菜单栏实时网速、CPU/内存状态、端口进程急救箱与多设备电量监控。

- `manifest.json`：v2 插件清单（`kind: nativeBundle`，`entry: SystemStatus.bundle`）。
- `Info.plist`：`NSPrincipalClass = OneBoardSystemStatusPluginEntry`。
- `build.sh`：编译并签名 `SystemStatus.bundle`。
- [Sources](Sources/README.md) — 插件源码与菜单栏自托管入口。
- [Tests](Tests/README.md) — 单元测试。

[返回 Plugins](../README.md)
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
