# Launcher · Services
启动器的索引、匹配、持久化、内联工具、手势与协调服务。
## 文件
- [CommandPaletteProviders.swift](CommandPaletteProviders.swift) — 聚合本机应用、OneBoard 动作、剪贴板、AI 账号、网关与自然文本兜底动作。
- [CommandPaletteProviders+BrowserTabs.swift](CommandPaletteProviders+BrowserTabs.swift) — 跨浏览器标签页搜索 `tab ` / `t ` / `标签 ` 前缀解析、模糊排序与快捷动作。
- [CommandPaletteProviders+CoreSources.swift](CommandPaletteProviders+CoreSources.swift) — 文件、应用、剪贴板、AI、网关、端口与终端命令召回扩展
- [CommandPaletteProviders+ScreenMemory.swift](CommandPaletteProviders+ScreenMemory.swift) — 命令面板内联回想记忆与个人知识库召回扩展
- [BrowserTabFetcher.swift](BrowserTabFetcher.swift) — 仅查运行中浏览器的并发 JXA 标签页采集、4s TTL 缓存、精准切换与关闭服务。
- [ShellCommandCatalog.swift](ShellCommandCatalog.swift) — 终端常用命令速查库与静态高危参数风险分析
- [FuzzyPinyinMatcher.swift](FuzzyPinyinMatcher.swift) — 中文、全拼、拼音首字母、驼峰缩写模糊匹配与 Frecency 打分。
- [InlineToolEvaluator.swift](InlineToolEvaluator.swift) — 递归下降算术计算器、时间戳互转、UUID、Base64/URL 与 JWT 解析。
- [InstalledAppIndex.swift](InstalledAppIndex.swift) — 本机应用扫描与原生图标缓存。
- [LauncherCoordinator.swift](LauncherCoordinator.swift) — 统一协调命令面板、全屏启动台、手势与 `⌘Space` 监听。
- [LauncherStore.swift](LauncherStore.swift) — GRDB 布局与使用频次持久化，支持「实用工具」默认文件夹及增量同步。
- [SpotlightFileSearchService.swift](SpotlightFileSearchService.swift) — 基于 `NSMetadataQuery` 的本机文件与文件夹搜索服务，支持 `f ` / `file ` 纯文件模式、多词/扩展名过滤与路径排除。
- [SpotlightOverrideMonitor.swift](SpotlightOverrideMonitor.swift) — 可选的 `⌘Space` 拦截器，关闭即恢复系统原生聚焦搜索。
- [TrackpadPinchMonitor.swift](TrackpadPinchMonitor.swift) — 运行时加载 `MultitouchSupport` 监听触控板四指捏合/张开。
