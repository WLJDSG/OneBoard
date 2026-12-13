# com.oneboard.plugin.network-capture · 网络抓包

OneBoard 官方原生 `.bundle` 插件：提供 HTTP/HTTPS 实时抓包、断点调试、重写与本地 Mock、证书管理、请求重放与 AI 工程交付工作台。

## 目录结构

- [manifest.json](manifest.json)：插件清单（`kind: nativeBundle`，`pluginApiVersion: 2`）。
- [Info.plist](Info.plist)：`NetworkCapture.bundle` 元数据与 `NSPrincipalClass`。
- [build.sh](build.sh)：独立编译并签名 `NetworkCapture.bundle` 及内嵌 `oneboard-capture-guardian` 监护程序。
- [Sources/README.md](Sources/README.md)：抓包模型、SQLite 仓储、引擎通信、工作台视图与插件入口。
- [Runtime/README.md](Runtime/README.md)：`oneboard_capture.py`、`CaptureProxyGuardian.swift` 与 `mitmproxy` 依赖锁定清单。
- [Tests/README.md](Tests/README.md)：抓包核心单测。

## 宿主动作

- `show`：打开抓包工作台窗口
- `isActive`：查询抓包工作台是否运行中
- `shutdown`：优雅停止抓包引擎并恢复系统代理

## 独立构建与打包验证

```bash
bash Plugins/com.oneboard.plugin.network-capture/build.sh
bash script/release_plugins.sh --plugin com.oneboard.plugin.network-capture --version 1.0.0 --dry-run
```
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
