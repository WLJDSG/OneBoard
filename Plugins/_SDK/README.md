# Plugins/_SDK · 原生动态插件共享 SDK

菜单栏与快捷键使用可选的 [features 清单](../../docs/架构与技术/插件与主题开发指南.md#功能入口)，沿用现有原生动作协议。

存放所有官方原生 `.bundle` 插件共用的桥接协议、轻量工具与 OneBoard 视觉样式对齐组件：

- [OneBoardPluginSDK.swift](OneBoardPluginSDK.swift) — 声明与宿主 `OneBoardCore/HostManagedHelperRuntime.swift` 对齐的纯 `@objc` 协议（`OneBoardPluginHostContext`、`OneBoardNativePluginEntryPoint`），避免 Swift ABI 与静态库符号冲突；同时提供本地化桥接、轻量进程执行器与卡片/按钮样式。
- [OneBoardPluginSQLite.swift](OneBoardPluginSQLite.swift) 提供原生插件访问本地 SQLite 的共享接口。
- [VideoExport.swift](VideoExport.swift) 供录屏与文件处理插件共用的原生裁剪和 GIF 导出实现。
- [resolve_codesign_identity.sh](resolve_codesign_identity.sh) 供各原生插件 `build.sh` 复用，优先匹配 `/Applications/OneBoard.app` 的 `TeamIdentifier` 解析可用签名证书。
- [Testing/](Testing/README.md) 独立开发测试的动作、状态和依赖接口。由测试目标显式引入，不改变插件运行时协议。

[原生示例](../_Templates/sample-native-plugin/README.md)演示同一动作的旧版调用、异步结果、限流与停用。签名和安装测试见[验收用例](../../script/tests/mcp_coverage/SDK.swift)。

自动化使用可选的 `performAutomation:requestJSON:beginCommit:completion:` 和 `cancelAutomation:`。旧插件继续使用原有动作和设置插槽。已批准的写入必须在同一数据库事务内领取一次提交许可，失败则回滚。回执、版本和业务写入同时生效。停用取消存量任务。声明字段本身不授予第三方访问权限，接入范围见 [MCP 实施方案](../../docs/架构与技术/MCP与自动化测试实施方案.md)。

> 以下划线开头的 `_SDK` 目录仅用于源码级复用，`script/build_plugin_catalog.py` 与 `script/release_plugins.sh` 会自动忽略它，不会将其当作独立插件打包发布。

[返回官方插件目录](../README.md)
