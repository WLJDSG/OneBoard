# 访达增强

本插件通过原生 Bundle 提供自定义访达菜单、场景策略、动作执行与设置编辑器。最低宿主为官网版 1.0.33，沿用内置访达增强的插件 ID。

| 入口 | 职责 |
| --- | --- |
| [manifest.json](manifest.json) | 市场元数据、权限、最低宿主版本和入口 |
| [Info.plist](Info.plist) | Bundle 标识、可执行文件、版本和主类 |
| [build.sh](build.sh) | 直接编译和签名 FinderEnhancements.bundle |
| [Sources](Sources/README.md) | 独立插件的生命周期、宿主连接和设置视图 |

## 独立更新

从仓库根目录运行以下命令，使用与宿主匹配的开发证书设置环境变量 `ONEBOARD_CODESIGN_IDENTITY`。正式增量打包由[官方插件流程](../README.md)指定该证书。

```sh
p=Plugins/com.oneboard.plugin.finder-enhancements
stage="$PWD/.build-work/finder-A"
nice -n 10 bash "$p/build.sh" "$stage"
cp "$p/manifest.json" "$stage/"
codesign --verify --deep --strict "$stage/FinderEnhancements.bundle"
export ONEBOARD_TEST_FINDER_PACKAGE="$stage"
(cd OneBoard && nice -n 10 swift test -j 4 --filter FinderCustomMenuTests)
```

`build.sh` 用 `FINDER_PLUGIN` 编译[控制器](../../OneBoard/App/FinderMenuController.swift)、[场景识别](../../OneBoard/App/FinderMenuAccessibility.swift)、[菜单策略](../../OneBoard/App/FinderMenuPolicy.swift)、[编辑器](../../OneBoard/App/FinderMenuEditor.swift)和[文件动作](../../OneBoard/Shared/FileIntegration/README.md)等共享源码。插件独立生成可执行文件，无需构建或链接 OneBoardKit。兼容实现也使用这些源码。只改菜单时更新本目录版本与插件日志并单独打包。涉及宿主 URL 命令、系统服务、App Group 协议、Finder Sync 或 Quick Look 扩展的改动需要同步验证、更新宿主。

## 生命周期与回退

宿主通过 `finder.protocol` 确认协议版本，先停止兼容监听，再通过 `finder.connect.v1` 传入启用的插件 ID 和 Finder Sync 状态。插件不自行注册系统服务。设置使用 `finder.menu` 和 `finder.menu.trash` 两个视图槽，菜单与文件模板之间通过同一组偏好和变更通知同步。断开时停止监听，清理临时选区和未执行请求。

旧宿主拒绝安装。新宿主在没有可用独立包时沿用兼容实现，手动关闭或卸载后不自动启用。已加载的原生包升级后重启生效。回退时退出 OneBoard，用已验签的旧版本 Bundle 及配套清单覆盖插件目录，保留偏好和权限，不走卸载流程。具体检查项见[迁移清单](../../docs/架构与技术/插件拆分合并与界面迁移清单.md)。
