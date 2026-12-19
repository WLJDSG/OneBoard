# Plugins/_SDK · 原生动态插件共享 SDK

存放所有官方原生 `.bundle` 插件共用的桥接协议、轻量工具与 OneBoard 视觉样式对齐组件：

- [OneBoardPluginSDK.swift](OneBoardPluginSDK.swift) — 声明与宿主 `OneBoardCore/HostManagedHelperRuntime.swift` 对齐的纯 `@objc` 协议（`OneBoardPluginHostContext`、`OneBoardNativePluginEntryPoint`），避免 Swift ABI 与静态库符号冲突；同时提供本地化桥接、轻量进程执行器与卡片/按钮样式。

> 以下划线开头的 `_SDK` 目录仅用于源码级复用，`script/build_plugin_catalog.py` 与 `script/release_plugins.sh` 会自动忽略它，不会将其当作独立插件打包发布。

[返回官方插件目录](../README.md)

- [VideoExport.swift](VideoExport.swift) 供录屏与文件处理插件共用的原生裁剪和 GIF 导出实现。
