# com.oneboard.plugin.launcher

全局搜索与启动台官方插件（`Launcher.bundle`），提供命令面板（`⌥Space`，接管聚焦时为 `⌘Space`，可输入「蓝牙」「显示器」「系统设置 Wi-Fi」等并按回车打开对应系统面板）、磨砂全屏启动台、拼音模糊匹配、内联即时工具与多插件联动跳转。

启动台主网格可用鼠标横向滚轮或触控板翻页。从空白处拖出选框后，拖动任一选中应用即可按原顺序一起移动，靠近页面边缘可跨页。拖动时整组仅预留一个位置，其他图标实时让位，松手后按原顺序展开并保存。将一组应用放到图标中心可新建或加入文件夹。按 Esc 或点击空白处取消选择。

## 目录结构

- `manifest.json`：插件清单（API v2、`oneboard.capability.launcher`）
- `Info.plist`：`NSBundle` 主类 `OneBoardLauncherPluginEntry`
- `build.sh`：独立编译与签名脚本
- `Sources/`：命令面板、启动台、拼音匹配、SQLite 存储、设置页与插件入口
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
