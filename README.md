# OneBoard

常驻菜单栏的 macOS 原生工具箱，整合截图、剪贴板、文件暂存、日历待办、系统增强和 AI 配置管理。

主程序目标为 **macOS 15+**；菜单栏管理需要 **macOS 26**。基于 SwiftUI、AppKit 和 SQLite，主要数据保存在本机。

## 安装与使用

打开 `build/OneBoard.dmg`，将 App 拖入“应用程序”后启动。点击菜单栏图标进入功能菜单或设置，在设置中按需开启功能、绑定快捷键和授权。

开启菜单栏管理后，左键在管理图标下方展开隐藏图标，右键打开主菜单；Option 点击查看永久隐藏区。设置页拖动图标即可分组和排序，图标溢出自动换行，使用后智能收起。外观支持跟随系统、浅色和深色；界面语言更改后重启生效。

## 功能

| 分类 | 内容 |
| --- | --- |
| 截图与文字 | 截图标注、手动长截图、屏幕录制、OCR、翻译、AI 文本处理 |
| 文件与记录 | 剪贴板历史、收藏模板、文件暂存、Finder 新建 |
| 日常工具 | 日历、待办、Mac 状态、桌面小组件、JSON、编码、密码与 JWT |
| 系统增强 | 命令面板（含本机 Spotlight 文件搜索）、全屏启动台、菜单栏管理、鼠标滚动、文件夹预览、网关切换 |
| 网络与接口 | 抓包、请求重放、收藏、调试规则、AI 代码与任务包、独立工作区实现 |
| 模型与账号 | 供应商配置、官方账号、代理、额度及用量 |
| 维护与更新 | 应用内自动更新、更新日志查看、菜单栏一键导出诊断日志 |

文件夹预览：可从 OneBoard“授权”页进入扩展管理，在“系统设置 → 通用 → 登录项与扩展”的快速查看类别中开启 OneBoard 文件夹预览。Finder 或桌面选中文件夹后按空格打开，再按空格关闭；窗口内可切换列表／图标，单击文件查看内容，双击子文件夹进入并通过返回按钮回到上级。

桌面小组件在 macOS 小组件库中添加 OneBoard，可查看设备电量与 AI 额度；小组件只读主应用写入的共享快照，主应用未运行时显示最近一次数据或空状态。

网络抓包从菜单栏菜单进入：直接点击开始，首次按提示完成证书授权，随后操作网页或 App，停止后将选中请求交给 AI。首次 HTTPS 接入需要在目标设备信任本机证书；详细步骤和模式限制见[抓包工作台说明](OneBoard/Modules/NetworkCapture/README.md)。

详细操作与权限见[使用指南](docs/使用指南/README.md)。iCloud 配置备份包含明文凭据；授权、备份和卸载前请确认相关数据范围。

## 开发

- [工程结构与模块职责](OneBoard/README.md)
- [开发约定](AGENTS.md) · [开发流程](docs/开发步骤/README.md)
- [打包与验证](docs/打包与修复流程/README.md) · [脚本说明](script/README.md)
- [文档导航](docs/README.md) · [开发日志](docs/开发日志/README.md)

从仓库根目录运行 `bash script/package_app.sh`。最终 `build/` 仅保留 `OneBoard.dmg`；编译缓存保留以加快后续构建。文档与多语言校验可分别运行 `python3 script/check_docs.py` 与 `python3 script/check_l10n.py`。真实桌面交互需单独验收。

## 卸载与许可

使用 App 菜单“彻底卸载并清理残留”；该操作会清理本机配置和凭据。

项目采用 [GPL-3.0](LICENSE)。第三方源码保留原有版权及许可；对应源码包位于 DMG 的隐藏目录 `.support/OneBoard-Source.tar.gz`（可在 Finder 中按 ⇧⌘G 输入 `/Volumes/OneBoard/.support` 访问）。菜单栏引擎的来源和修改见[集成说明](OneBoard/Modules/MenuBarOrganizer/Engine/ONEBOARD-INTEGRATION.md)。
