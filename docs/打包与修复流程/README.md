# 打包与验证

## 标准发布

先按[开发流程](../开发步骤/README.md#验证代码)完成本次影响范围内的验证，再从仓库根目录执行；Release 构建由打包脚本完成：

```bash
bash script/package_app.sh
hdiutil verify build/OneBoard.dmg
```

脚本按需构建密码库、Rust 代理、主程序、Finder 扩展和菜单栏引擎，嵌入 Helper 与资源后签名。先校验临时镜像，再替换最终安装包。

`build/` 只保留 `OneBoard.dmg`。DMG 安装窗口只显示 OneBoard 和“应用程序”链接，固定为 660×460pt 的拖拽安装窗口，使用双分辨率背景。对应源码归档位于卷内隐藏的 `.support/OneBoard-Source.tar.gz`，包含构建脚本、锁定依赖与 SHA-256 清单；Finder 中按 ⇧⌘G 输入该路径即可访问。卸载使用 App 自带入口，不在安装页放置脚本。

打包布局由 `script/dmg_settings.py` 管理，背景由 `script/dmg_background.swift` 生成，背景引用使用系统原生书签，并在最终镜像重新挂载后验证解析；`dmgbuild` 及其锁定依赖仅安装到 `.build-work/dmg-tools`，不随应用分发。

## 签名与缓存

默认选择可用的开发证书，正式 Bundle ID 保持 `com.oneboard.mac`。正式构建优先匹配 `/Applications/OneBoard.app` 当前 Team ID，并以 `subject.OU` 固定主应用与扩展的 Designated Requirement，避免更新或证书续期后 TCC 权限与扩展信任失效；正式 Bundle ID 不再静默回退 ad-hoc（仅临时开发可用 `ONEBOARD_ALLOW_ADHOC_SIGN=1`）。日常更新直接退出应用后覆盖 `/Applications/OneBoard.app`，不要先执行彻底卸载（卸载会 `tccutil reset`），并避免与 `.build-work/OneBoard.app` 混用同一 Bundle ID。安装验收沿用同一证书，不用 ad-hoc 替代。签名不等于公证或商店上架验收。

发布临时产物位于 `.build-work/`，成功后清理临时 App、镜像暂存区和外部源码归档。依赖缓存、SwiftPM `.build/` 与代理 `target/` 保留用于增量构建；失败保留诊断产物及上次成功安装包。

只构建独立开发 App：

```bash
ONEBOARD_BUNDLE_ID_SUFFIX=.dev2 bash script/build_app_bundle.sh
```

产物暂存 `.build-work/OneBoard.app`。不要把卸载用户数据作为更新前置。

## 产物验收

- `hdiutil verify` 返回 VALID；检查源码归档与本次源码一致。
- 涉及扩展或跨进程组件时，只读挂载最终 DMG，核对 App 的深度签名、Finder 扩展、代理及菜单栏组件；检查结束卸载镜像。
- 真实 hover、拖放、菜单点击、权限与首次打开需在 macOS 图形会话验证；测试或包校验不能替代。
- 受限环境的签名、缓存或磁盘镜像失败要区分环境问题；重试受限操作走现有授权机制，不通过清空系统配置解决。

菜单栏图标缺失见[专项诊断](主图标缺失排查.md)，功能约束见[工程约束](../工程约束/README.md)。诊断过程和测试数量仅写开发日志，不在本页追加历史修订。
