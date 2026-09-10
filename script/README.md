# 脚本入口

以下命令均从仓库根目录执行；SwiftPM 命令进入 `OneBoard/`。完整发布步骤见[打包与修复流程](../docs/打包与修复流程/README.md)。

| 脚本 | 用途 |
| --- | --- |
| `build_crypto_library.sh` | 准备静态密码库 |
| `build_thaw_engine.sh` | 构建第三方菜单栏引擎 |
| `build_app_bundle.sh` | 构建并签名 App |
| `package_app.sh` | 生成标准 DMG |
| `package_source.py` | 生成对应版本源码包及 SHA-256 清单 |
| `uninstall.sh` | 用户主动卸载与数据清理 |
| `诊断菜单栏.command` | 收集菜单栏诊断信息 |
| `repair_menu_bar_config.py` | 定向检查及修复菜单栏异常配置 |
| `probe_codex_app_server.py` | 验证 App Server 协议边界 |
| `check_mouse_scroll_*.py` | 滚轮节奏、投递与指针验证 |
| `test_proxy_parent_exit.py` | 代理父进程退出验证 |
| `tests/` | 代理、设置冷启动及配置修复回归 |

诊断与修复脚本的参数以各脚本入口为准；卸载和配置修复不是构建前置步骤。脚本文件名保持稳定，避免破坏已有命令与文档引用。

`package_app.sh` 在镜像校验成功后清理发布临时产物，保留编译缓存，最终只保留 `build/OneBoard.dmg`。独立 `build_app_bundle.sh` 的 App 暂存 `.build-work/OneBoard.app`。
