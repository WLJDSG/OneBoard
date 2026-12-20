# Tests · Core

基础设施层回归：外观切换揭幕遮罩与私有数据仓储（SQLite/Keychain 迁移）。

## 文件
- [ChannelPolicyTests.swift](ChannelPolicyTests.swift) — 双渠道进程、插件和存储边界。
- [AppearanceRevealTests.swift](AppearanceRevealTests.swift) — 切换时旧外观覆盖内容、下一主队列轮次揭幕、最新点击拥有遮罩。
- [PrivateDataRepositoryTests.swift](PrivateDataRepositoryTests.swift) — SQLite 私密库持久化凭据（无需 Keychain）、应用密钥迁入 SQLite、外部供应商导入与展示元数据持久化。
- [FeaturePluginAndEventBusTests.swift](FeaturePluginAndEventBusTests.swift) — 领域事件总线发布/订阅、微内核插件幂等注册与截图选区状态机流转。
- [PluginSettingsSchemaTests.swift](PluginSettingsSchemaTests.swift) — 插件 `settingsPages` 解码、`kind=theme` 前向兼容及 JS `oneboard.config` / `onConfigChanged` / `onAction` 回调。
- [ProcessRunnerTests.swift](ProcessRunnerTests.swift) — 外部子进程标准输出/错误捕获与超时自动终止。
- [SettingsLayoutStoreTests.swift](SettingsLayoutStoreTests.swift) — 设置页侧边栏分组排序、跨组移动、核心页锁定与恢复默认。
- [ThemeCSSCompilerTests.swift](ThemeCSSCompilerTests.swift) — CSS 样式子集双向解析/序列化、别名兼容与行级语法诊断。
- [ThemeEngineTests.swift](ThemeEngineTests.swift) — 主题预设、主色派生、草稿预览、`.obtheme.zip` 导出导入与 `OneBoardThemeDidChange` 通知。
- [CoreRustBridgeTests.swift](CoreRustBridgeTests.swift) — `CoreRustBridge` 动态加载 `liboneboard_ffi.dylib` 的 JSON/脱敏/洗表/搜索/`.obbackup` 加解密 C-ABI 集成测试。
- [ResourceManagerTests.swift](ResourceManagerTests.swift) — macOS `ResourceManager` 6 大子系统（CPU 上限、内存警告淘汰、有界任务队列、引擎空闲超时、256KB 缓存拦截、低电量降频）单元测试。

[返回 Tests](../README.md)
