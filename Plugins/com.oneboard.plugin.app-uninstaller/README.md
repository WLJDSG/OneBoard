# com.oneboard.plugin.app-uninstaller · 应用卸载残留清理

OneBoard 首个从 `OneBoard/Modules/` 抽离的官方原生 `.bundle` 动态插件：监听 `/Applications`、`~/Applications` 与 `~/.Trash`，检测应用移入废纸篓后扫描关联残留文件与系统隐私权限（TCC），支持一键移入废纸篓与权限重置，并动态注入「文件与访达」设置页卡片。

通过「文件与访达」中的应用管理按钮、快捷搜索或启动台菜单进入。独立窗口按选择扫描文件与授权；卸载将应用移入废纸篓，清理需要另行选择。已移除候选根据废纸篓、偏好与缓存等同名目录及可读的用户授权记录查找，未注册组件也可能出现，需核对路径。大小按每项最多 4000 个目录条目估算。系统受限授权转到系统设置。

## 目录结构

- [manifest.json](manifest.json) — v2 插件清单（`kind: "nativeBundle"`，`entry: "AppUninstaller.bundle"`）
- [Info.plist](Info.plist) — 原生 Bundle 元数据（`NSPrincipalClass = OneBoardAppUninstallerPluginEntry`）
- [build.sh](build.sh) — 独立编译并签名 `AppUninstaller.bundle`（仅依赖系统框架、系统 `libsqlite3` 与 `Plugins/_SDK`）
- [Sources/](Sources/README.md) — 插件入口、FSEvents 监听、残留扫描清理与 SwiftUI 界面源码
- [Tests/](Tests/README.md) — 残留扫描与匹配回归测试

## 本地构建与增量发布

```bash
# 仅本地编译签名测试
bash Plugins/com.oneboard.plugin.app-uninstaller/build.sh

# 仅增量发布本插件到 WLJDSG/OneBoard-Plugins（不重编 OneBoard 本体）
bash script/release_plugins.sh --plugin com.oneboard.plugin.app-uninstaller --version 1.0.0
```

[返回官方插件目录](../README.md)
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
