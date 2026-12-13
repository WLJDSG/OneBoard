# com.oneboard.plugin.clipboard

剪贴板官方插件（`Clipboard.bundle`），提供剪贴板历史采集、顶部速览条、图片 OCR、常用模板与保留策略设置。

## 目录结构

- `manifest.json`：插件清单（API v2、`oneboard.capability.clipboard-history` / `oneboard.capability.clipboard-templates`）
- `Info.plist`：`NSBundle` 主类 `OneBoardClipboardPluginEntry`
- `build.sh`：独立编译与签名脚本
- `Sources/`：剪贴板模型、SQLite 仓库、监控、OCR 索引、视图与插件入口
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
