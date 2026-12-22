# Tests · Core

基础设施层回归：外观切换揭幕遮罩与私有数据仓储（SQLite/Keychain 迁移）。

## 文件

- [PluginAliasTests.swift](PluginAliasTests.swift) 验证旧 ID 的启停、依赖去重、重启回读及独立旧包优先级。
- [PluginStorageTests.swift](PluginStorageTests.swift) 验证第三方 JS 插件旧配置归属、同前缀 ID 读写隔离和卸载边界。

- [MCPClientConfigurationTests.swift](MCPClientConfigurationTests.swift) 在临时根中验证四端配置、冲突保护、回退与写入中断恢复。
- [ToolAccessTests.swift](ToolAccessTests.swift) 验证授权边界、会话关闭、消息限制和本机审计。
- [AutomationBrokerTests.swift](AutomationBrokerTests.swift) — 自动化提交许可、撤权、路由声明兼容、分页范围与队列取消。
- [AppearanceRevealTests.swift](AppearanceRevealTests.swift) — 切换时旧外观覆盖内容、下一主队列轮次揭幕、最新点击拥有遮罩。
- [PrivateDataRepositoryTests.swift](PrivateDataRepositoryTests.swift) — SQLite 私密库持久化凭据（无需 Keychain）、应用密钥迁入 SQLite、外部供应商导入与展示元数据持久化。
- [FeaturePluginAndEventBusTests.swift](FeaturePluginAndEventBusTests.swift) — 领域事件总线发布/订阅、微内核插件幂等注册、来源冲突、访达增强重装、文件插件市场归档与截图选区状态机流转。运行 `testFileMarketplaceArchivesPreserveDisabledState` 时将 `ONEBOARD_FILE_ARCHIVES` 指向仅含访达增强和文件暂存各一个官方签名包的目录，文件名为 `<完整插件 ID>-<版本>.obplugin.zip`。缺少该环境变量时跳过归档用例。`testFilePackageScopeAndRollback` 由 [test_file_package.py](../../../script/tests/test_file_package.py) 生成新旧市场夹具并运行。
- [PluginSettingsSchemaTests.swift](PluginSettingsSchemaTests.swift) — 插件 `settingsPages` 解码、`kind=theme` 前向兼容及 JS `oneboard.config` / `onConfigChanged` / `onAction` 回调。
- [ProcessRunnerTests.swift](ProcessRunnerTests.swift) — 外部子进程标准输出/错误捕获与超时自动终止。
- [SettingsLayoutStoreTests.swift](SettingsLayoutStoreTests.swift) — 设置页侧边栏分组排序、跨组移动、核心页锁定与恢复默认。
- [ThemeCSSCompilerTests.swift](ThemeCSSCompilerTests.swift) — CSS 样式子集双向解析/序列化、别名兼容与行级语法诊断。
- [ThemeEngineTests.swift](ThemeEngineTests.swift) — 主题预设、主色派生、草稿预览、`.obtheme.zip` 导出导入与 `OneBoardThemeDidChange` 通知。
- [CoreRustBridgeTests.swift](CoreRustBridgeTests.swift) — `CoreRustBridge` 动态加载 `liboneboard_ffi.dylib` 的 JSON/脱敏/洗表/搜索/`.obbackup` 加解密 C-ABI 集成测试。
- [ResourceManagerTests.swift](ResourceManagerTests.swift) — macOS `ResourceManager` 6 大子系统（CPU 上限、内存警告淘汰、有界任务队列、引擎空闲超时、256KB 缓存拦截、低电量降频）单元测试。

[返回 Tests](../README.md)
