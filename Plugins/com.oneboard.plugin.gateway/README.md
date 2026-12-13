# com.oneboard.plugin.gateway · 网关

OneBoard 官方原生 `.bundle` 插件：保存多套网络网关与 DNS 方案，实时探测本机网络状态，并通过白名单受控 Helper 免密切换。

## 目录结构

- [manifest.json](manifest.json)：插件清单（`kind: nativeBundle`，`pluginApiVersion: 2`）。
- [Info.plist](Info.plist)：`Gateway.bundle` 元数据与 `NSPrincipalClass`。
- [build.sh](build.sh)：独立编译并签名 `Gateway.bundle`。
- [Sources/README.md](Sources/README.md)：插件源码（入口、数据模型、Helper 与切换服务、设置页与浮窗）。
- [Tests/README.md](Tests/README.md)：网关配置、Helper 权限与切换回归测试。

## 宿主插槽与动作

- 设置页插槽：`settings.gateway`
- 宿主动作：`toggle`、`show`、`close`、`activeProfileTitle`、`listProfiles`、`switchProfile`、`helperStatus`、`installHelper`、`uninstallHelper`、`refreshHelperStatus`

## 独立构建与打包验证

```bash
bash Plugins/com.oneboard.plugin.gateway/build.sh
bash script/release_plugins.sh --plugin com.oneboard.plugin.gateway --version 1.0.0 --dry-run
```
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
