# Core · Plugins

微内核插件体系的契约、注册表与运行时，编译进独立底层 target `OneBoardCore`。

## 文件

- [FeaturePluginRegistry.swift](FeaturePluginRegistry.swift) — 内置插件描述符（`OneBoardPluginDescriptor`）、稳定 ID 清单（`OneBoardPluginID`）、启用状态持久化与 `FeaturePluginRegistry`（幂等启动、按插件隔离退订、热卸载）。
- [DomainEventBus.swift](DomainEventBus.swift) — `OneBoardDomainEvent` 标记协议、剪贴板相关领域事件与进程内 `DomainEventBus`，用于切断模块间双向直接依赖。
- [PluginManifest.swift](PluginManifest.swift) — `manifest.json` 模型与校验，含 `apiVersion`、运行轨道类型、权限声明风险分级及 `minHostVersion` SemVer 比较。可选 automation 声明解码失败时保留原有插件入口。
- [PluginSignatureVerifier.swift](PluginSignatureVerifier.swift) — SHA-256 摘要 + Ed25519 公钥验签与吊销列表校验，公钥可由 `Info.plist` 的 `OneBoardPluginMarketplacePublicKey` 覆盖。
- [SettingsLayoutStore.swift](SettingsLayoutStore.swift) — 设置页侧边栏分组、排序、显隐持久化与内置/外部插件页面描述符解析。
- [JSPluginRuntime.swift](JSPluginRuntime.swift) — 基于 JavaScriptCore 的轨道 1 沙箱：按声明权限拦截剪贴板/通知桥接，后台串行队列执行并带超时熔断。
- [HostManagedHelperRuntime.swift](HostManagedHelperRuntime.swift) — 轨道 2 宿主托管 Helper 进程运行时，负责拉起、终止与回收；`InstalledPluginRecord` 记录安装态。原生自动化入口要求签名、主体类归属、包内动作和清单一致。
- [InstalledPluginStore.swift](InstalledPluginStore.swift) — 外部插件安装/卸载、文件与日程合包按组和 ID 选取与替换、本地与开发者热重载、官方市场远端索引（默认 `WLJDSG/OneBoard-Plugins` `catalog.json`）与缓存、运行时日志、安全模式与 `shutdownAllHelpers()` 统一回收。停用、重载、卸载和更新时使[自动化会话](../Automation/README.md)中的旧路由失效。

## 边界

本目录只放与 UI 无关的插件机制；设置页在 `App/PluginsSettingsView.swift`，宿主装配与内置插件注册在 `App/OneBoardPluginsBootstrap.swift`，具体业务能力仍留在各 Modules；独立官方外部插件源码统一维护在根目录 [Plugins/](../../../Plugins/README.md)，通过 `script/release_plugins.sh` 增量签名并发布到 `WLJDSG/OneBoard-Plugins`。

[返回 Core](../README.md) · [工程结构](../../README.md)
