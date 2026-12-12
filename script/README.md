# 脚本入口

以下命令均从仓库根目录执行；SwiftPM 命令进入 `OneBoard/`。完整发布步骤见[打包与修复流程](../docs/打包与修复流程/README.md)。

## 发布与构建

| 脚本 | 用途 |
| --- | --- |
| `build_crypto_library.sh` | 下载并校验 OpenSSL 源码，准备 CryptoBridge 静态密码库 |
| `build_capture_runtime.sh` | 下载并校验锁定版本的 mitmproxy 抓包运行时 |
| `build_folder_preview.sh` | 构建并签名文件夹 Quick Look 预览扩展 |
| `build_app_bundle.sh` | 编译宿主、Finder/预览/小组件扩展与 Helper，组装并签名 App |
| `dev_app.sh` | 开发快速通道：debug 增量编译 + 复用 app 骨架，改一行约 17 秒出可运行包（仅本地迭代） |
| `package_app.sh` | 发布入口：组装 App、生成并校验最终 DMG |
| `release_github.sh` | 提取更新日志、打包 DMG、生成 `releases.json` 与 SHA-256 并发布到 GitHub Releases |
| `extract_changelog.py` | 从 `CHANGELOG.md` 提取指定版本的更新日志段落 |
| `build_releases_manifest.py` | 从 `CHANGELOG.md` 与历史 Release 生成静态 `releases.json` 清单 |
| `build_plugin_catalog.py` | 打包插件目录为 `.obplugin.zip` 并生成含 SHA-256 校验的 v2 插件仓库 `catalog.json` |
| `build_dmg.py` | 生成 DMG 窗口布局与可移植的 Finder 背景书签 |
| `verify_dmg.sh` | 挂载并校验镜像内容、签名与结构 |
| `bundle_resources.py` | 复制并校验 SwiftPM 依赖所需的资源 bundle |
| `package_source.py` | 打包对应源码与锁定构建配方，输出 SHA-256 清单 |
| `dmg_settings.py` | 确定性的 Finder 布局，不修改 Finder 偏好 |
| `dmg_background.swift` | 渲染 DMG 窗口背景图 |
| `dmg_bookmark.swift` | 生成 Finder 背景书签 |
| `dmg-requirements.txt` | DMG 构建所需的 Python 依赖 |
| `uninstall.sh` | 用户主动卸载与数据清理，不是构建前置步骤 |
| `clean_workspace.sh` | 清理本地过时构建残留与 `.DS_Store`（`--caches` 可选清重型编译缓存） |

## 文档与结构

| 脚本 | 用途 |
| --- | --- |
| `check_docs.py` | 校验目录 README 覆盖、Markdown 相对链接与开发日志月份索引 |
| `check_l10n.py` | 校验 `L10n` 中文词条在 `English.swift` 中的覆盖率与 `%@` 占位符一致性 |
| `analyze_module_graph.py` | 按符号归属推断 `OneBoardKit` 内部模块依赖，输出连接度、循环依赖与叶子候选（拆分 target 前的评估工具） |

## 诊断与配置

| 脚本 | 用途 |
| --- | --- |
| `诊断菜单栏.command` | 只读收集菜单栏诊断信息 |
| `repair_menu_bar_config.py` | 检查 ControlCenter 配置副本并输出定向修复副本，不修改系统原件 |
| `probe_codex_app_server.py` | 无凭据探测 Codex App Server 协议门槛 |

## 回归验证

| 脚本 | 用途 |
| --- | --- |
| `check_mouse_scroll_async.py` | 跨进程目标校验的异步行为 |
| `check_mouse_scroll_cadence.py` | 持续滚轮输入节奏与真实 `NSScrollView` |
| `check_mouse_scroll_delivery.py` | 滚轮事件投递到真实 AppKit 窗口 |
| `check_mouse_scroll_nonblocking.py` | 慢 AX 回复下滚轮拦截不阻塞 |
| `check_mouse_scroll_pointer.py` | 平滑尾帧期间的指针移动 |
| `check_mouse_scroll_regions.py` | 同一窗口多个滚动视图间的尾帧隔离 |
| `mouse_scroll_fixture.py` | 滚轮验证共用的运行时桩与夹具 |
| `test_capture_bandwidth.py` | 回环带宽中继的字节保真 |
| `test_capture_guardian.py` | 代理租约恢复（假 `networksetup`） |
| `test_capture_runtime.py` | 真实 mitmdump 回环夹具 |
| `test_proxy_parent_exit.py` | 父进程退出后代理释放端口 |
| `tests/` | 文件夹预览、设置冷启动、菜单栏修复等脚本化回归 |

诊断与修复脚本的参数以各脚本入口为准；验证脚本只使用回环或临时目录，不修改用户真实配置。脚本文件名保持稳定，避免破坏已有命令与文档引用；新增脚本需同步本页。

`package_app.sh` 在镜像校验成功后清理发布临时产物，保留编译缓存，最终只保留 `build/OneBoard.dmg`。独立 `build_app_bundle.sh` 的 App 暂存 `.build-work/OneBoard.app`，扩展构建产物同样留在 `.build-work/`。
