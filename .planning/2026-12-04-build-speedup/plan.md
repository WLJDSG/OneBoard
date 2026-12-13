# 构建与打包提速优化清单

基线日期 2026-12-04。机器 M3 / 8 核（4P+4E）/ 16GB，Xcode 27.2，SwiftPM release。
执行任一批次前后都按第 5 节同一口径重测，不要凭感觉判断收益。

## 1. 实测基线

| 场景 | 耗时 |
| --- | --- |
| 无改动增量 `swift build -c release -j 4` | 4 s（实际编译 1.25 s） |
| 改 `Core/Utilities/Constants.swift`（OneBoardCore） | 8.7 s |
| 改 `Modules/Calendar/Models/CalendarGrid.swift`（OneBoardKit） | **103.8 s** |
| 完整打包 `package_app.sh` | 上表编译时间 + 约 1~2 min 流水线 |
| `swift build`（debug，无改动） | 0.4 s |
| `swift build`（debug，改一个 OneBoardKit 文件，`-j 8`） | **6.7~10.2 s** |
| `script/dev_app.sh`（debug 增量 + 复用 app 骨架，改一个文件） | **17 s** |
| `script/build_app_bundle.sh`（release，编译已是最新时的纯组装） | 约 91 s |

## 2. 根因

1. **OneBoardKit 单 target + release 默认 WMO（主因）**：约 1000 个文件、10 万行装进一个 target，`swift build -c release` 默认 `-whole-module-optimization`（`release.yaml` 中出现 16 次），整个模块是一个编译单元，产物为单个 47MB 的 `OneBoardKit.o`、22MB 的 `primary.d`。任何一行改动都要整模块重编，这是 104 s 的来源。
2. **并行度**：`build_app_bundle.sh:29` 默认 `hw.ncpu/2 = 4`，并 `nice -n 10`。注意：WMO 单编译单元下 `-j` 对主编译任务几乎无效，只影响 cargo、链接与多 target。
3. **三个扩展每次无条件重编**：FinderSync（`build_app_bundle.sh:204`）、Widgets（`:241`）、FolderPreview（`build_folder_preview.sh:12`）都是直接 `xcrun swiftc -O`，没有增量判断。
4. **打包链固定开销**：Cargo release、CryptoBridge 静态 OpenSSL、139MB / 206 文件的 mitmproxy `ditto`、逐组件 `codesign`、DMG 生成 + `hdiutil verify` + `verify_dmg.sh` 挂载深校验、每次 `pip install`。
5. **缓存位置**：`HOME=/private/tmp/oneboard-home`（当前 0 字节）、`CLANG_MODULE_CACHE_PATH=/private/tmp/oneboard-module-cache`（342M）。`/private/tmp` 会被系统按未访问时间清理，一旦被清就要重建 620M 的 `SDKExplicitPrecompiledModules`（663 项），那一次会凭空多几分钟。项目里 `.build-work/swift-module-cache`（127M）只有 `clean_workspace.sh` 引用，构建脚本并未使用。

## 3. 优化项

### 批次 A：脚本层，低风险

#### A1 三个扩展改为按时间戳增量编译

- **现状**：每次打包都无条件 `xcrun swiftc -O` 编译 FinderSync / Widgets / FolderPreview。
- **改法**：抽一个 `needs_rebuild <产物> <源文件...>`，比较产物与全部输入的 mtime；未变化则跳过编译，但仍要执行复制、改 Bundle ID、签名（这些很快）。FinderSync 源文件是两个固定文件，FolderPreview 是 `FolderPreviewExtension/*.swift` 通配，Widgets 是两个固定文件。
- **预期**：每次打包省 10~25 s。
- **风险**：低。改完必须验证：touch 一个扩展源文件后重新打包，确认二进制 mtime 更新；不 touch 时确认日志显示跳过。

#### A2 缓存目录迁出 `/private/tmp`

- **现状**：`build_app_bundle.sh:57-58`。
- **改法**：默认值改为 `$BUILD_DIR/build-home` 与 `$BUILD_DIR/swift-module-cache` 并 `mkdir -p`；`.build-work/` 已在 `.gitignore` 中。顺带把闲置的 `.build-work/swift-module-cache` 统一为唯一模块缓存。
- **预期**：不提升日常速度，但消除 `/tmp` 被清理后那一次异常长的构建。
- **风险**：低。`HOME` 改到项目内后首次构建会重建 manifest 缓存（一次性几秒）；需确认 SwiftPM 不会往该 HOME 写需要额外权限的内容。

#### A3 pip 安装前先探测

- **现状**：`package_app.sh:38` 每次 `pip install`，会联网查索引。
- **改法**：先用 `"$DMG_PYTHON" -c "import dmgbuild, ds_store, mac_alias"` 探测，失败才安装。
- **预期**：省 1~10 s，网络差时更多。
- **风险**：低。`dmg-requirements.txt` 版本变化时需要强制重装，可留一个 `ONEBOARD_FORCE_PIP=1` 开关。

#### A4（可选）打包校验开关

- **现状**：`hdiutil verify` 与 `verify_dmg.sh`（挂载后 `codesign --verify --deep --strict` + spctl）。
- **改法**：加 `ONEBOARD_SKIP_DMG_VERIFY=1` 才跳过，默认仍全量校验。
- **预期**：省 15~40 s。
- **风险**：中。跳过就失去交付前最后一道校验，只允许本地快速迭代使用，发布前禁止开启。

### 批次 B：开发流程，不改代码

#### B1 日常验证用 debug，只有出包用 release

- **现状**：日常即使只想确认"能不能编过"，也要付 104 s，因为脚本只做 `-c release`。
- **改法**：不改脚本。日常直接 `cd OneBoard && nice -n 10 swift build -j 8 --disable-sandbox`（debug 不走 WMO，按文件增量）；需要安装包时才跑 `script/package_app.sh`。
- **实测（2026-12-04）**：debug 无改动 0.4 s；改一个 OneBoardKit 文件 6.7~10.2 s，为 release 的 **1/10 ~ 1/15**。
- **风险**：debug 二进制带断言、性能不同，不能替代 release 验收；涉及性能、内存、并发时序的验证仍须走 release。
- **配套**：已写入 [docs/开发与发布/开发流程](../../docs/开发与发布/开发流程.md)"验证代码"一节。

#### B2 临时提高并行度（不建议改默认值）

- **改法**：`ONEBOARD_BUILD_JOBS=8 script/package_app.sh`。
- **预期**：对 WMO 主编译任务几乎无收益，只对 cargo、链接、多 target 有效。
- **风险**：低，但会打满 CPU 影响同时使用；因此不改默认值。

#### B3 开发快速通道 `script/dev_app.sh`（已落地）

- **问题**：光 debug 编译快还不够——想看界面仍要 `package_app.sh`，其中 release 编译 104 s + 纯组装 91 s + DMG 流水线 1~2 min，一次改动约 3 分 15 秒。
- **91 s 组装开销的来源**：`codesign --verify --deep --strict` 扫 139MB mitmproxy 运行时两次（capture runtime 一次 + 整个 app 一次）、`ditto` 复制 139MB/206 文件、`capture-guardian` 每次无条件 `swiftc -O`、`strip` 三个二进制、解压 LaunchAtLoginHelper、反复重签。
- **改法**：
  - `build_app_bundle.sh` 增 `ONEBOARD_BUILD_CONFIG`（默认 `release`）与 `ONEBOARD_DEV_FAST`（默认 0）。`DEV_FAST=1` 时：保留已有 app 骨架不删、跳过 strip、复用已复制的 mitmproxy 与 LaunchAtLoginHelper、`--deep` 校验降为逐层 `--strict`、capture runtime 跳过深校验与版本探测。
  - `capture-guardian` 改为 `needs_rebuild` 增量；`build_capture_runtime.sh` 增 `ONEBOARD_SKIP_CAPTURE_VERIFY`。
  - 新增 `script/dev_app.sh`：默认 debug 快速构建到 `.build-work/OneBoard.app`；`--install` 覆盖 `/Applications` 并重启；`--release` 可复用同一通道做 release 快速组装。
- **实测（2026-12-04，改一个 OneBoardKit 文件）**：**17 s** 出可运行 app（原路径 195 s），无改动 7 s；首次把 release 骨架切到 debug 需一次全量 debug 编译，约 69 s。
- **注意**：debug 与 release 共用同一个 `build.db`，跑过一次 `package_app.sh` 后的第一次 `dev_app.sh` 会重编一遍 debug（实测 79 s），之后恢复 7~17 s。这是配置来回切换的固有代价，不是增量失效。
- **风险与边界**：
  - `DEV_FAST=1` 跳过了对 139MB 运行时的深签名校验，只允许本地迭代；`package_app.sh` 不受影响，正式路径行为不变。
  - debug 版二进制 84MB（未 strip）替代 release 的 47MB，**不能用于交付，也不能代替性能/内存验收**；`--install` 会覆盖 `/Applications/OneBoard.app`，之后必须重新打包安装正式版。

### 批次 C：结构性改造

#### C1 拆分 OneBoardKit（唯一根治手段）

- **现状**：`Package.swift` 中 OneBoardKit 的 `sources: ["App", "Core", "Modules", "Shared"]`，单模块单编译单元。
- **进度（2026-12-04）**：第 1 步「依赖矩阵」已完成，见 [module-dependency-matrix.md](module-dependency-matrix.md)，工具为 `script/analyze_module_graph.py`。结论有两条修正：
  - 原候选 **TextTools / Todo / Calendar 都不是叶子**：TextTools 出边 5、被 6 个模块依赖；Todo 与 Calendar 真双向，且被 `Shared/Permissions`、`Shared/Shortcuts` 反向引用。
  - 31 个业务模块里有 **29 个同属一个大 SCC**，根因是 5 类「注册中心反向依赖」：`Shared/MenuBar`（22 个模块）、`Shared/Shortcuts`（8 个）、`Shared/Permissions`（6 个 + App）、`Core/Database`（5 个 store）、`Shared/Widgets`（5 个）。不先解环，按 `Modules/*` 拆 target 会直接编译失败。
  - 另有 3 组真双向必须合并而不是拆开：Calendar↔Todo、Screenshot↔ScreenRecording、AIModels↔4 个 Accounts。
- **改法**（按矩阵结论重排，仍分步）：
  1. ~~出模块间引用矩阵~~（已完成）。
  2. **解环**：先抽 `OneBoardUI`（`Core/Theme` + `Shared/UI`，剪掉 `Core/Theme → App(SettingsTab)` 与 `Shared/UI → Modules/AIModels` 两条边），这一项被 25 个模块引用、风险最低收益最高；再按 [矩阵文档第 4.2 节](module-dependency-matrix.md) 逐条给注册中心定协议（Updates→App、Widgets、Database 门面、Permissions、Shortcuts、MenuBar）。
  3. 解环后按 `OneBoardUI → OneBoardDatabase → OneBoardCapture(Screenshot+ScreenRecording) → OneBoardPlanning(Calendar+Todo) → OneBoardAIModels(AIModels+Accounts) → 剩余叶子` 的顺序拆。
  4. `Package.swift` 的 `documentation()` 扫描、`exclude` 列表与 `Tests/` 目录同步调整，每拆一个 target 跑一次编译 + 打包 + 功能抽查。
- **预期**：改一个模块内文件只重编该模块，热路径预计从 104 s 降到 15~30 s 级（**需实测**）。收益来自"参与重编的文件数下降"，模块内部仍是 WMO，并没有消除 WMO。
- **风险**：高。`Package.swift` 用目录扫描 + `sources` 白名单生成，拆分要连带改文档扫描与测试依赖；改动面大，必须分批且可回退。

#### C2（备选）release 关闭 WMO

- **结论（2026-12-04 实测）：不采纳，保留 WMO。**
- 参数**确实生效**：`swift build -c release -v -Xswiftc -no-whole-module-optimization` 的编译命令行里，`-whole-module-optimization` 之后紧跟 `-no-whole-module-optimization`，后者覆盖前者。所以「SwiftPM 会覆盖用户参数」的担心可以排除。
- 但代价无法接受：非 WMO 全量构建 **`-j 4` 与 `-j 2` 两次都在 10 分钟处仍未完成**（被超时终止），而 WMO 全量约 2.5 分钟。任何参数变化、`clean`、切分支都要重付这笔钱，抵消掉增量收益。
- 附带风险：关闭 WMO 损失跨文件内联与泛型特化，截图渲染、滚动、数据库批处理等热点可能变慢，与第 5 节的功能/性能抽查冲突。
- 因此 release 继续用 WMO；热路径提速走 B1（日常 debug）+ C1（解环后拆 target）两条路。

## 4. 明确不做

- 不删 `build.db`（103MB）或 `SDKExplicitPrecompiledModules`（620M / 663 项）：删完下一次是全量重建，只会更慢。
- 不为提速关闭代码签名、`strip`：影响交付可信度与 macOS 权限稳定性。
- 不在同一仓库并发执行构建、测试或打包：`package_app.sh` 的锁会直接失败。

## 5. 验收口径

每项落地后按同一方式重测，结果补到本目录 README：

1. 无改动：`swift build -c release -j 4` 应 ≤ 5 s。
2. 改 OneBoardKit 单文件（touch 即可）：记录秒数，与 103.8 s 对比。
3. 完整打包：`time script/package_app.sh`，记录总时长，确认 `verify_dmg.sh` 通过。
4. 扩展增量：touch 一个 FinderSync 源文件后打包，确认产物更新；不 touch 时确认跳过编译。
5. 功能抽查：安装后菜单栏、截图、剪贴板、Finder 扩展、Widget 各点一次，提速不能以功能缺失为代价。

## 6. 建议执行顺序

A3 → A1 → A2 → B1 → B3 →（观察一周）→ C1 的第一步（只做依赖矩阵）→ 再决定是否拆 → C2 仅在愿意做性能对比时评估。

**当前状态（2026-12-04）**：A1~A4、B1、B3 已落地并实测；C1 第 1 步（依赖矩阵）完成；C2 实测否决。日常热路径 195 s → 17 s，剩下的只有 C1 拆 target 能影响 release 侧的 104 s。

理由：A 批次是脚本局部改动，当天就能验证；B1/B3 不改产品代码但收益最大，前提是先接受 debug 验收的边界；C1 是唯一根治手段，但必须先摸清依赖，没有矩阵就动手大概率拆到一半卡在循环依赖。
