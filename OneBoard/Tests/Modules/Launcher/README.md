# Tests · Launcher
Launcher 模块的拼音模糊匹配、内联工具与持久化布局回归测试。
## 文件
- [BrowserTabFetcherTests.swift](BrowserTabFetcherTests.swift) — 覆盖跨浏览器标签页 JXA 输出解析、`tab` 前缀解析、模糊排序、4s 缓存与权限拒绝记录。
- [FuzzyPinyinMatcherTests.swift](FuzzyPinyinMatcherTests.swift) — 覆盖中文、全拼、拼音首字母、驼峰缩写与 Frecency 加权。
- [CommandPaletteScreenMemoryTests.swift](CommandPaletteScreenMemoryTests.swift) — 覆盖命令面板内联屏幕记忆的触发门禁与 `mem` / `回忆` 前缀解析。
- [InlineToolEvaluatorTests.swift](InlineToolEvaluatorTests.swift) — 覆盖递归下降计算器、时间戳、UUID、Base64/URL 与 JWT 解析。
- [LauncherStoreTests.swift](LauncherStoreTests.swift) — 覆盖 GRDB `v12` 迁移、默认「实用工具」文件夹、增量应用同步与 CloudSync 往返。
- [LaunchpadGridGeometryTests.swift](LaunchpadGridGeometryTests.swift) — 覆盖启动台网格数学坐标、非重叠槽位与合并热区命中测试。
- [LaunchpadPagingPhysicsTests.swift](LaunchpadPagingPhysicsTests.swift) — 覆盖翻页速度采样、橡皮筋阻尼与快扫/阈值吸附决策。
- [SpotlightFileSearchServiceTests.swift](SpotlightFileSearchServiceTests.swift) — 覆盖 Spotlight 文件搜索前缀解析、路径排除、类型标签及混合排序权重。
[返回 Modules](../README.md)
