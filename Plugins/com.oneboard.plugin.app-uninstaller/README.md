# com.oneboard.plugin.app-uninstaller · 应用卸载残留清理

OneBoard 首个从 `OneBoard/Modules/` 抽离的官方原生 `.bundle` 动态插件：监听 `/Applications`、`~/Applications` 与 `~/.Trash`，检测应用移入废纸篓后扫描关联残留文件与系统隐私权限（TCC），支持一键移入废纸篓与权限重置，并动态注入「文件与访达」设置页卡片。

通过设置侧栏「日常工具 → 应用管理」、「文件与访达」中的应用管理按钮、快捷搜索或启动台菜单进入。打开窗口自动发现已移除候选，按选择扫描文件与授权，清理后复查并移除没有剩余项目的条目；卸载将应用移入废纸篓，清理需要另行选择。已移除候选根据废纸篓、偏好与缓存等同名目录及可读的用户授权记录查找，未注册组件也可能出现，需核对路径。大小按每项最多 4000 个目录条目估算。隐私授权只展示系统仍能定位应用、已允许或有限允许且有处理入口的记录。macOS 无法解析已卸载应用的标识时，隐藏其历史授权，仍可清理匹配的文件。隐藏记录不会撤销系统权限。通过应用管理或启动台卸载时，确认框会列出将自动重置的权限，无须逐项勾选。确认后先按应用重置并复查，再将应用移入废纸篓。需要手动处理的权限先在系统设置关闭。取消验证、重置失败、复查仍有权限或发现未确认的新权限时，应用保留在原位。已重置的权限无法自动恢复。授权记录不完全可读时，确认框提示可能漏扫。直接从访达移除应用只能触发事后扫描。可重置的权限按应用标识与服务逐项执行，完全磁盘访问等受限操作需管理员验证。需手动处理的项目可打开对应设置页，返回窗口自动复查，并保留仍有效的勾选。已移除应用优先显示废纸篓中的名称和图标，清空废纸篓后优先读取本机缓存，缺少记录时由应用标识推断名称，并用首字占位。展示名称不用于匹配文件。

开启卸载监听后，插件在启动和发现新应用时为应用程序目录中的第三方应用保存名称和 128 像素图标。通过应用管理卸载时也会在移入废纸篓前更新。缓存位于 `~/Library/Caches/com.oneboard.mac/AppUninstallerIdentities`，最多 512 条，每条不超过 96 KB，按最近写入时间淘汰，90 天过期。部分清理保留记录，清理后复查没有剩余文件和授权时删除对应记录。

发现已移除应用和执行清理前，检查应用程序、输入法及插件目录，排除包内扩展、登录项、XPC 服务、辅助程序和仍有可执行文件的后台服务。安装器选择程序按宿主命名空间与文件名推断关联标识。同厂商的其他应用仍独立判断。

卸载前和移入废纸篓后均按主应用的包结构识别嵌套插件、扩展、登录项、辅助应用和启动服务。包内组件随应用移走，包外的偏好、缓存及服务等按组件标识匹配，默认不勾选。清理前重新检查其他已安装宿主，保留共用数据。废纸篓内仍有主应用时，关联组件不再单独生成推断条目。清空废纸篓并关闭窗口后，名称和图标缓存不能用于推断组件归属。系统管理的扩展和独立特权工具需通过对应厂商的卸载流程处理。

共享容器标识不作为已移除应用的证据。扫描和清理均排除 Apple 与 OneBoard 的共享数据。第三方共享容器需要与应用签名中声明的组标识一致，默认不勾选。

用户资源库的 Services、QuickLook、Spotlight、PreferencePanes 和 Contextual Menu Items 按包标识关联。带可识别归属后缀的扩展可独立提供已移除候选，访达服务还须声明 NSServices。未能确认归属的自建工作流不按名称匹配。独立扩展默认不选中。开启系统目录扫描时，有应用包信息的应用和卸载监听另查 /Library 下的对应目录。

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
