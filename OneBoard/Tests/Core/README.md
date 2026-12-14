# Tests · Core

基础设施层回归：外观切换揭幕遮罩与私有数据仓储（SQLite/Keychain 迁移）。

## 文件
- [AppearanceRevealTests.swift](AppearanceRevealTests.swift) — 切换时旧外观覆盖内容、下一主队列轮次揭幕、最新点击拥有遮罩。
- [PrivateDataRepositoryTests.swift](PrivateDataRepositoryTests.swift) — SQLite 私密库持久化凭据（无需 Keychain）、应用密钥迁入 SQLite、外部供应商导入与展示元数据持久化。
- [FeaturePluginAndEventBusTests.swift](FeaturePluginAndEventBusTests.swift) — 领域事件总线发布/订阅、微内核插件幂等注册与截图选区状态机流转。
- [PluginSettingsSchemaTests.swift](PluginSettingsSchemaTests.swift) — 插件 `settingsPages` 解码、`kind=theme` 前向兼容及 JS `oneboard.config` / `onConfigChanged` / `onAction` 回调。
- [ProcessRunnerTests.swift](ProcessRunnerTests.swift) — 外部子进程标准输出/错误捕获与超时自动终止。
- [SettingsLayoutStoreTests.swift](SettingsLayoutStoreTests.swift) — 设置页侧边栏分组排序、跨组移动、核心页锁定与恢复默认。
- [ThemeCSSCompilerTests.swift](ThemeCSSCompilerTests.swift) — CSS 样式子集双向解析/序列化、别名兼容与行级语法诊断。
- [ThemeEngineTests.swift](ThemeEngineTests.swift) — 主题预设、主色派生、草稿预览、`.obtheme.zip` 导出导入与 `OneBoardThemeDidChange` 通知。

[返回 Tests](../README.md)
