# OneBoard 工程结构

这里是 SwiftPM 工程根目录，也是全部功能实现的归属目录。按职责分为应用装配、基础设施、功能模块和独立运行组件。

| 目录 | 负责什么 |
| --- | --- |
| [App_minimal](App_minimal/README.md) | 极简程序入口，创建并持有菜单栏状态项 |
| [MCP](MCP/README.md) | 按连接启动的标准输入输出桥接程序 |
| [MCPTransport](MCPTransport/README.md) | 桥接程序和宿主共用的本机通信与进程身份校验 |
| [App](App/README.md) | 应用启动、退出、全局设置及模块装配 |
| [Core](Core/README.md) | 数据库、主题、本地化、微内核插件底座及基础工具 |
| [Modules](Modules/README.md) | 22 个用户功能模块，含各模块职责说明 |
| [Shared](Shared/README.md) | 权限、快捷键、浮窗、Finder 请求等跨模块系统协调 |
| [Modules](Modules/README.md) | 微内核仅保留核心更新与配置同步模块，业务能力由 `Plugins/` 提供 |
| [FinderSync](FinderSync/README.md) | Finder 独立扩展及菜单请求 |
| [FolderPreviewExtension](FolderPreviewExtension/README.md) | 文件夹 Quick Look 预览、目录导航和文件检查 |
| [Widgets](Widgets/README.md) | WidgetKit 桌面小组件扩展，展示设备电量与 AI 额度 |
| [Resources](Resources/README.md) | 主应用图标、权限、隐私与系统声明 |
| [Tests](Tests/README.md) | 宿主回归测试 |
| [Package.swift](Package.swift) | SwiftPM 目标、编译范围和依赖声明 |
| [Package.resolved](Package.resolved) | SwiftPM 锁定依赖版本 |

## 编译与运行关系

`App_minimal` 编译为 OneBoard 可执行程序；`Core/Localization`、`Core/Extensions`、`Core/Utilities` 与 `Core/Plugins` 编译为底层基础库 `OneBoardCore`；`Core/Database` 与 `Core/Theme` 分别编译为 `OneBoardPersistence` 与 `OneBoardDesignSystem`；`Modules/TextTools`、`Modules/NetworkCapture`、`Modules/LocalIntelligence`（含设置视图与本地嵌入引擎）、`Modules/AppUninstaller` 与 `Modules/MouseScrolling` 分别编译为独立业务库 `OneBoardTextTools`、`OneBoardNetworkCapture`、`OneBoardLocalIntelligence`、`OneBoardAppUninstaller`、`OneBoardMouseScrolling`；`App`、`Shared` 与其余功能模块编译为 `OneBoardKit`，密码 C 接口单独编译为 `CryptoBridge`。独立业务库通过 `Core/OneBoardCoreExports.swift` 再导出给 `OneBoardKit`，跨库依赖一律经由 `OneBoardModuleHooks` 注入的闭包或 `OneBoardCore` 中的通知/事件契约，不反向引用 `OneBoardKit`。

以下实现直接归属对应功能，保留各自构建方式：

- 模型代理已随 [com.oneboard.plugin.ai-hub](../Plugins/com.oneboard.plugin.ai-hub/README.md) 抽离为独立插件。

FinderSync、FolderPreviewExtension 和 Widgets 由打包脚本构建为独立扩展。以上独立组件都不会作为 OneBoardKit 源码重复编译。

## 新代码放在哪里

- 先按用户功能选择 Modules 下的模块；只服务一个功能的实现留在该模块。
- 跨功能系统协调放 Shared，通用持久化、视觉、本地化和基础工具放 Core。
- App 只做应用装配；App_minimal 保持极简，不承载业务逻辑。
- 大模块使用 Models、Services、ViewModels、Views，原生窗口可使用 WindowManagement；小模块可平铺，不创建空层级。
- 新增或调整模块时同步本目录与模块 README。实现细节以源码为准，产品用法见根 README，工程约束统一见 AGENTS.md。

## 目录边界说明

模型代理已移入所属功能模块；根目录不再单独维护 Vendor 与 ProxySidecar。各目录保留职责说明。App_minimal、CryptoBridge、FinderSync 保留独立边界，避免为目录形式改变程序入口、链接与扩展行为。

构建与发布命令见[打包与修复流程](../docs/开发与发布/打包与发布流程.md)。
