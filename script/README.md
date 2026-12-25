# 脚本入口

以下命令均从仓库根目录执行；SwiftPM 命令进入 `OneBoard/`。完整发布步骤见[打包与发布流程](../docs/开发与发布/打包与发布流程.md)。

## 发布与构建

| 脚本 | 用途 |
| --- | --- |
| `build_environment.sh` | 宿主与插件构建共用的 Xcode 和 macOS SDK 选择逻辑 |
| `build_crypto_library.sh` | 下载并校验 OpenSSL 源码，准备 CryptoBridge 静态密码库 |
| `build_capture_runtime.sh` | 下载并校验锁定版本的 mitmproxy 抓包运行时 |
| `build_folder_preview.sh` | 构建并签名文件夹 Quick Look 预览扩展 |
| `build_app_bundle.sh` | 编译宿主、Finder/预览/小组件扩展与 Helper，组装并签名 App |
| `dev_app.sh` | 开发快速通道：debug 增量编译 + 复用 app 骨架，改一行约 17 秒出可运行包（仅本地迭代） |
| `package_app.sh` | 发布入口：组装 App、生成并校验最终 DMG |
| `release_github.sh` | 提取更新日志、打包 DMG、生成 `releases.json` 与 SHA-256 并发布到 GitHub Releases |
| `release_plugins.sh` | 增量或全量打包 `Plugins/` 下的官方外部插件、进行 Ed25519 签名并发布到 `WLJDSG/OneBoard-Plugins` |
| `extract_changelog.py` | 从 `CHANGELOG.md` 提取指定版本的更新日志段落 |
| `build_releases_manifest.py` | 从 `CHANGELOG.md` 与历史 Release 生成静态 `releases.json` 清单 |
| `build_plugin_catalog.py` | 打包插件目录为 `.obplugin.zip`、支持文件与日程插件分组合包、单插件增量合并与 Ed25519 签名并生成 v2 `catalog.json` |
| `sign_remote_endpoints.py` | 生成并校验 Ed25519 签名的远程桌面信令入口清单 `remote-endpoints.json` |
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

## 文档与结构校验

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

## 回归测试套件

所有脚本层验证与回归驱动统一归拢在 [tests/](tests/README.md)（涵盖文件夹预览、设置冷启动、菜单栏修复、鼠标滚轮真实视口回归、网络抓包运行时/守护/带宽、以及代理父进程退出检查）。

诊断与修复脚本的参数以各脚本入口为准；验证脚本只使用回环或临时目录，不修改用户真实配置。新增脚本需同步本页或 `tests/README.md`。

`package_app.sh` 在镜像校验成功后清理发布临时产物，保留编译缓存，最终只保留 `build/OneBoard.dmg`。独立 `build_app_bundle.sh` 的 App 暂存 `.build-work/OneBoard.app`，扩展构建产物同样留在 `.build-work/`。

## 插件兼容与动作盘点

- `check_clipboard.swift` 用独立剪贴板检查微信混合图片格式、访达文件与单项写回。运行 `nice -n 10 xcrun swiftc -j 4 Plugins/com.oneboard.plugin.clipboard/Sources/PasteboardTypeMapper.swift script/check_clipboard.swift -o .build-work/check-clipboard && .build-work/check-clipboard`。
- `check_plugin_rollback.py` 在 macOS 上用 Git 提交 `f83e627` 和工作区的清单校验器分别加载签名包。运行 `python3 script/check_plugin_rollback.py --pair finder-enhancements 旧包父目录 新包父目录`。目录下应有完整插件 ID 子目录，可追加同格式的 `--pair` 验证 screenshot、file-staging、app-uninstaller、launcher 和 local-intelligence。同时指定访达增强与文件暂存或 calendar 与 todo 时，额外覆盖对应组新旧包的四种同进程组合。仅用于可信官方夹具，会在独立进程执行插件入口。临时副本位于 .build-work，不安装应用。
- `check_action_catalog.py` 用 Python 3.9 及以上扫描官方 manifest、Swift 入口、宿主布局和调用。运行 `python3 script/check_action_catalog.py` 检查差异。新增动作须先在 GROUPS 分类，再用 `--candidate` 输出到临时文件，人工核对差异后更新基线。变更 Swift 分派写法时同步检查匹配规则。
- `action_catalog.json` 是静态对照基线。插件 ID 省略 `com.oneboard.plugin.` 前缀，`actions` 按策略分组，`policies` 给出分类、理由和用例。`requiresConsent` 列明身份、记录范围、逐次确认要求及相关用例，`exportedTools` 默认空，`dynamic` 保留待核实的调用。基线不能直接授权或执行工具。检查脚本同时核对[全功能回归清单](../docs/架构与技术/MCP全功能自动化覆盖清单.md)，反向测试见 [test_action_catalog.py](tests/test_action_catalog.py)。
