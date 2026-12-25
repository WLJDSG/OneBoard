# com.oneboard.plugin.file-staging

文件暂存官方插件（`FileStaging.bundle`），提供灵动岛文件暂存区、拖曳中转与扫码局域网互传。

## 目录结构

- `manifest.json`：插件清单（API v2、`oneboard.capability.file-staging` / `oneboard.capability.lan-drop`）
- `Info.plist`：`NSBundle` 主类 `OneBoardFileStagingPluginEntry`
- `build.sh`：独立编译与签名脚本
- `Sources/`：暂存模型、SQLite 仓库、拖拽检测、LanDrop 服务、视图与插件入口
- `Tests/`：灵动岛暂存区滚轮滚动等回归测试
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
