# com.oneboard.plugin.launcher

全局搜索与启动台官方插件（`Launcher.bundle`），提供命令面板（`⌥Space`）、磨砂全屏启动台、拼音模糊匹配、内联即时工具与多插件联动跳转。

## 目录结构

- `manifest.json`：插件清单（API v2、`oneboard.capability.launcher`）
- `Info.plist`：`NSBundle` 主类 `OneBoardLauncherPluginEntry`
- `build.sh`：独立编译与签名脚本
- `Sources/`：命令面板、启动台、拼音匹配、SQLite 存储、设置页与插件入口
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
