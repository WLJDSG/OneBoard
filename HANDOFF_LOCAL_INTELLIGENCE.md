# OneBoard 本地智能插件升级交接文档（给 WorkBuddy 执行）

> 历史记录，以下路径相对于仓库根目录，版本和步骤以当前源码为准。
> 目标插件：`Plugins/com.oneboard.plugin.local-intelligence`
> 生成时间：2026-12-18

---

## 一、背景与当前状态

本轮已完成 **两大功能升级 + 1 个文件扫描 Bug 修复** 的全部代码编写，并通过了 `swiftc -parse` 语法检查与 `python3 script/check_l10n.py` 多语言校验。
因受限沙箱环境无法调用 Xcode Swift 6.2 工具链执行完整编译，**尚未执行 `swift build`、插件打包、App 安装与实机联调**。

请接手完成：**完整编译修复（如有类型/并发/访问级别编译报错）→ 打包安装 → 两项功能端到端验证**。

---

## 二、覆盖范围与改动清单（共 16 个文件）

### 模块 A：本地知识库问答升级 + 文件自动扫描 Bug 修复

1. **修复文件扫描与实时监听失效 Bug**
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/LocalIntelligencePluginEntry.swift`
     - 在插件 `activate()` / `deactivate()` 中独立启停 `ScreenMemoryFileIndexer.shared.startHotspotWatcher()` 与 `startPeriodicBackgroundScan()`，不再绑定录屏采集开关。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryCaptureScheduler.swift`
     - 移除 `stop()` 中对 `ScreenMemoryFileIndexer.shared.stopHotspotWatcher()` 的误杀调用。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryFileIndexer+HotspotWatcher.swift`
     - 新增 `startPeriodicBackgroundScan()`（启动 6 秒后首次增量扫 + 每 30 分钟低功耗守卫周期扫，带防重入锁）。
     - 将网页归档目录 `WebArchiveService.archiveDirectoryURL` 加入 `watchedDirectoriesForCurrentScope()`。
     - 修复 `flushWatchedPaths()` 超过批大小 16 时直接 `removeAll()` 丢弃剩余待索引文件的问题。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Views/ScreenMemoryExplorerView+Scope.swift`
     - 监听 `fileIndexEnabled`、`fileIndexIncludeCode`、`fileIndexScopeRaw` 变化，实时刷新目录监听并触发增量扫描。

2. **本地检索精度与 Agentic RAG 问答升级**
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryStore+Search.swift`
     - 引入标准 RRF（`1 / (60 + rank)`）+ Top-Rank Bonus 融合 FTS5 与语义向量排名。
     - 修复 `keptFilePaths` 单文件仅保留 1 个 chunk 的折叠缺陷，改为同一文件最多保留 **3 个最相关片段**。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryStore+FileIndex.swift`
     - 新增 `chunkIndex(fromFrameID:)`、`fetchFileChunks(path:range:)`、`extractDocumentOutline(path:maxEntries:)`，支持按目录/章节精读长文档。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryQAComposer.swift`
     - 提升上下文窗口与单文件片段上限（单文件 3 片段、`maxGroups: 8`、`perFrameLimit: 900`、`maxTotalChars: 5400`）。
   - **新增** `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/LocalIntelligence/Services/ScreenMemoryReranker.swift`
     - 本地精排器（`tobi/qmd` 风格 Position-Aware Blending，无本地模型或超时自动静默回退 RRF 序）。
   - **新增** `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/LocalIntelligence/Services/ScreenMemoryAgenticRAG.swift`
     - 有界 2 轮 Agentic RAG 控制器，提供 3 个本地只读工具：`search_kb`（换词重搜）、`get_doc_outline`（查看文档大纲）、`read_doc_section`（按片段范围精读）。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Views/ScreenMemoryExplorerView+RecallPipeline.swift`
     - 在 `runDeepSemanticSearch` 中串联 `ScreenMemoryReranker.shared.rerank` 与 `ScreenMemoryAgenticRAG.run`。

---

### 模块 B：离线网页归档升级（双轨快照 + DOM 提取升级 + 内置双模阅读器）

1. **双轨离线归档（`index.md` + `snapshot.html`）**
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/WebArchiveService.swift`
     - `WebArchiveFrontmatter` 新增 `author`、`publishedAt`、`excerpt`、`hasSnapshot` 字段（保留默认参数兼容旧归档）。
     - `WebArchiveResult` 新增 `snapshotFileURL: URL?`。
     - 新增 `snapshotFileURL(forIndexFileURL:)` 与 `stripFrontmatter(from:)` 辅助方法。
     - `archiveHTML(...)` 落盘同目录 `snapshot.html` 与 `index.md`，并立即入库知识库。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/WebArchiveService+Capture.swift`
     - 新增 `buildOfflineSnapshotHTML(rawHTML:pageURL:title:localizedImageMap:)`：剥离 `<script>` / `<noscript>` / `meta refresh`，注入 `<meta charset="utf-8">` 与 `<base href>`，并将图片及 `data-src` / `data-original` 等懒加载属性改写为本地 `./assets/XX.jpg|png`，复用同一份离线图片。
     - 升级 `renderPageInOffscreenWebView(url:)`：由固定 2s sleep 改为正文长度稳定性轮询 + 轻滚动触发懒加载（上限约 3.2s）。
     - `downloadImageData` 新增 `data:image/...;base64,...` 内联图解码与现代 `Accept` 请求头；`localizeImages` 返回 `urlMap` 供快照复用。
     - `compileBlockAllRuleList()` 开放为 internal，供内置阅读器共用禁网规则。

2. **DOM 正文提取与去噪升级**
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/WebArchiveService+DOMScript.swift`
     - 升级为 Readability/Defuddle 风格评分（链接密度惩罚、正/负语义类名加权、代码块与段落密度加权），扩展常见正文容器选择器。
     - 自动提取 `author` / `publishedAt` / `excerpt` 元数据。
     - 剔除代码块行号槽与复制按钮；支持 `<picture>`、`srcset` 最高分辨率选图、`<figure>/<figcaption>`、`<details>/<summary>`、`<dl>`、`<del>`、`<mark>` 及 KaTeX/MathJax TeX 公式保留。

3. **内置离线双模阅读器与 UI 接入**
   - **新增** `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Views/WebArchiveReaderWindow.swift`
     - 独立原生窗口 `WebArchiveReaderWindowManager.shared.open(indexFileURL:)`。
     - 顶部紧凑工具栏支持 **「纯净阅读」**（自适应深浅色排版、内联 `./assets/` 图片）与 **「原始快照」**（禁网 `WKWebView` 加载本地 `snapshot.html`）切换，并提供「原网页」「Finder」「外部打开」入口；外链点击自动交给默认浏览器打开。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Views/WebArchiveHUDWindow.swift`
     - `previewResult(_:)` 改为打开内置阅读器 `WebArchiveReaderWindowManager.shared.open(indexFileURL:)`。
   - `Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Views/ScreenMemoryExplorerView+RecallPipeline.swift`
     - `memoryPreviewSheet` 的「查看离线版」与 `openHitPrimary` 的「离线版」均改为打开内置阅读器。
   - `OneBoard/Core/Localization/English.swift`
     - 已补齐 5 条新增英文词条（`离线阅读器`、`纯净阅读`、`原始快照`、`外部打开`、`无法读取归档文件`）。

---

## 三、WorkBuddy 执行步骤

请按以下顺序在仓库根目录执行：

```bash
cd .
```

### 1. 编译本地智能插件（重点关注 Swift 6.2 类型与并发校验）

```bash
bash Plugins/com.oneboard.plugin.local-intelligence/build.sh
```

- 如果出现任何编译错误（如跨文件 `private`/`internal` 可见性、`Sendable`、类型推断或 API 签名差异），请直接修复并重新执行上述命令直至输出 `Built & signed: .../LocalIntelligence.bundle`。
- 注意：如果 `WebArchiveService` / `ScreenMemoryAgenticRAG` / `ScreenMemoryReranker` 有现存单元测试，请一并运行测试确认通过。

### 2. 校验多语言词条完整性

```bash
python3 script/check_l10n.py
```

- 必须保持 `重复词条：0 条`、`缺失英文翻译：0 条`、`全部通过`。

### 3. 编译并安装 OneBoard.app 到本机

```bash
bash script/dev_app.sh --install
```

- 安装完成后，确认 `/Applications/OneBoard.app`（及内置/加载的 `LocalIntelligence.bundle`）时间戳已更新为本次构建时间，并重启 OneBoard 生效。

---

## 四、功能验收清单（两个功能均需验证）

### 验收 1：知识库文件扫描与问答
1. **文件自动扫描**：在「回想 / 本地知识库」开启文件索引（关闭录屏采集也可），在监控目录新建或修改一个 `.md`/`.txt` 文档，确认无需重启即可被自动扫描入库并可搜到。
2. **多片段召回与问答**：对包含多个章节的本地长文档提问，确认检索能命中同一文档的多个片段，问答结果能准确引用正文细节（而非只输出文件名或漏答后半段内容）。

### 验收 2：离线网页归档与双模阅读器
1. **双轨落盘**：对任意技术文章（如博客、GitHub、公众号或 SPA 文档站）触发「归档当前网页」，检查归档目录下同时生成了：
   - `index.md`（含 `author`/`excerpt`/`snapshot` 等 frontmatter、干净正文与 `./assets/` 图片）
   - `snapshot.html`（离线原始快照）
   - `assets/`（本地化配图）
2. **双模阅读器**：点击归档 HUD 的「预览」或知识库卡片上的「离线版」：
   - 弹出内置离线阅读器窗口（不再用外部 App 裸开 `.md`）。
   - 在 **「纯净阅读」** 与 **「原始快照」** 间切换正常，图片离线可见，点击正文链接在默认浏览器打开。
3. **自动入库检索**：归档完成后直接在知识库中搜索文章正文关键词，确认立即能搜到并能通过问答命中该网页内容。
