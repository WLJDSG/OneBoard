# com.oneboard.plugin.mouse-scrolling · 鼠标滚动

OneBoard 官方原生 `.bundle` 插件：为外接普通鼠标提供平滑滚动、滚轮方向反转与自定义手感曲线。

## 目录结构

- [manifest.json](manifest.json)：插件清单（`kind: nativeBundle`，`pluginApiVersion: 2`）。
- [Info.plist](Info.plist)：`MouseScrolling.bundle` 元数据与 `NSPrincipalClass`。
- [build.sh](build.sh)：独立编译并签名 `MouseScrolling.bundle`。
- [Sources/README.md](Sources/README.md)：插件源码（入口、配置模型、滚轮事件接管引擎与设置卡片）。
- [Tests/README.md](Tests/README.md)：滚轮动画与边界条件回归测试。

## 宿主插槽与动作

- 设置页插槽：`launcher.mouseScrolling` / `settings.mouseScrolling`
- 宿主动作：`refresh`

## 独立构建与打包验证

```bash
bash Plugins/com.oneboard.plugin.mouse-scrolling/build.sh
bash script/release_plugins.sh --plugin com.oneboard.plugin.mouse-scrolling --version 1.0.0 --dry-run
```
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
