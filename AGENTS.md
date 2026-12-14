# OneBoard 工作约定

## 默认规则

- 开工确认 cwd、仓库、分支及已有改动；仅修改请求范围，不覆盖未提交工作，不顺带清理用户数据。
- 动手改代码前，先排查与当前修改、新增或删除功能有关联性的全部功能与入口（如侧边栏、菜单栏、快捷键、快捷搜索、本地化文案、测试与文档），避免漏掉关联部分。
- 沿用 SwiftUI/AppKit、SwiftPM、GRDB 和现有命名；UI 遵循 `@MainActor`，数据库沿用异步接口与事务，保留迁移和协议兼容。
- 生产代码日志统一使用 `AppLogger`（不新增裸 `print()`）；常驻 `Timer` 必须按需启停并设置 `tolerance`，禁止在主线程执行同步文件读取或子进程 `waitUntilExit`，外部子进程优先使用带超时保护的 `ProcessRunner`。
- SwiftPM 根目录为 `OneBoard/`，正式 Bundle ID 为 `com.oneboard.mac`。主目标 macOS 15，资源仍有 14 声明，不能据此宣称兼容 14。
- `App_minimal` 只持有状态项并启动应用；业务在 OneBoardKit。模型代理 ProxyRuntime 由 Cargo 独立构建，不合并其入口。
- 自有代码按功能命名，保留第三方源码版权与 LICENSE，以及必要的外部协议、历史存储键和模块标识。
- 可逆且已授权的常规选择自行推进；无法确定的业务语义、数据安全或外部影响只暂停相关步骤。禁止把卸载或清空配置作为常规验证前置。
- **高可用原型先行与上线收口**：修改本项目 UI 或页面布局前，优先直接在现有高可用原型样板间（`docs/原型样板间/`，运行 `bash docs/原型样板间/run-preview.sh` 交互预览或 `--render-all` 导出高清图）中增量更新并直接呈现给用户确认，不再另起一次性临时预览；用户不确定方向时可在原型中给出对比方案供选择，确认后再改 `OneBoard/` 源码。迭代期间仅对本次改动项标注 `.iterating` / `.planned` 状态；**修复或新功能开发完成并上线后，必须把样板间对应模块同步更新并收口为「已上线」（`.launched`）基线**，移除临时高亮与过时方案开关，避免状态持续堆叠。
- **紧凑界面与全局隐藏滚动条**：界面布局保持紧凑、减少无意义留白；所有可滚动视图统一隐藏系统滚动条（`.hideAppKitScrollIndicators()`）。
- **UI 图标与组件优先查库复用**：遇到图标或 UI 组件设计需求时，先从下表开源图标库与组件库中检索设计规范、动效或 SVG 资源（检索清单见 [UI 组件库与图标库参考](docs/架构与技术/UI图标与组件库.md)），仅在无合适方案时再自行绘制或实现（引入外部 SwiftPM 依赖仍需先确认）：
  - **AI 品牌图标**：`Lobe Icons`（`github.com/lobehub/lobe-icons`，OpenAI/Claude/Gemini/DeepSeek 等矢量 SVG）
  - **通用矢量图标**：`Hugeicons`（`hugeicons.com/icons`）、`Phosphor Icons`（`phosphoricons.com`）、`Lucide`（`lucide.dev`）、`Remix Icon`（`remixicon.com`）、`Tabler Icons`（`tabler.io/icons`）
  - **SwiftUI / macOS 组件与动效**：`Pow`（`github.com/EmergeTools/Pow`，微交互/转场动效）、`SwiftUIX`（`github.com/SwiftUIX/SwiftUIX`，macOS 扩展组件）
  - **Agent / 仪表盘设计参考**：`HeroUI`（`heroui.com`）、`beUI`（`beui.dev`）、`BoardUI`（`boardui.com`）、`shadcn/ui`（`ui.shadcn.com`）、`Watermelon UI`（`ui.watermelon.sh`）

## 跨平台复用与性能资源纪律

- **禁止重复造轮子与跨平台重复写业务规则**：新增功能前先查共享领域内核（`CoreRust`）是否已有实现；领域模型、协议、文本/加密算法、去重与同步规则必须在共享层单点实现，平台层只写原生系统适配与 UI。
- **禁止无意义常驻**：非高频插件与重型引擎（LLM、OCR、抓包、全盘索引）不得随宿主无条件常驻，必须严格按三级按需加载或独立子进程运行并在空闲超时后退出释放。
- **禁止无界缓存与无界任务队列**：所有缓存必须声明容量上限、TTL 与淘汰策略（大图像/大文件不进常驻内存）；所有异步任务必须受统一 `ResourceManager` 并发限流、背压与取消控制。
- **禁止不必要的大数据深拷贝**：跨模块/跨进程传递高清图像或大块二进制优先采用所有权转移或共享内存缓冲区，严禁多级字节拷贝或 Base64 中转。
- **禁止未经 Benchmark 的性能改动**：所有声称性能优化的改动必须附带修改前后的基准对比数据，具体预算与门禁见 [跨平台性能与资源管理规范](docs/架构与技术/跨平台性能与资源管理规范.md)。
- **禁止未经授权与越权的后台采集**：屏幕记忆、剪贴板、MITM 抓包与证书安装必须具备显式授权、租约恢复与卸载清理；高危或不可信插件强制走独立进程或沙箱隔离。

## 文案与产品判断

- 界面文案只写真实影响和下一步；不写显而易见的免责声明、不存在的选项或伪条件。
- 删除/危险操作只说明会删除什么；只有保留项确实可能被影响时才说明保留。不要写“西红柿炒鸡蛋（不要五花肉版）”这类解释不存在选项的文案。
- 禁止 AI 腔：不堆叠“仅…不会…请放心”，不重复用户已经知道的事实，不用不准确或贬低性的分类词。
- 先判断产品语义再改文案；默认模型、高级兼容参数这类实现细节不应暴露给普通用户。

## 目录与 README

- 每个自有目录（含子目录）都必须有 `README.md`：一句话说明目录职责，并列出其中的文件、子目录及用途；新增、移动或删除文件后同步更新对应 README。
- 目录 README 只描述本目录内容；模块职责留在模块 `README.md`，全局规则只维护在本文件，不重复抄写。
- `.agents/` 放随代码维护的 agent 技能，`.planning/` 放历史任务计划与进度（不代表当前实现），`.workbuddy/` 是本地会话记忆且不入库；三者不要互相复制内容。
- 例外：`*.xcassets`、`*.imageset`、`*.colorset`、`*.appiconset`、`*.xcworkspace`、`*.xcodeproj` 等资源或工程容器不额外添加 README。

## 测试组织

- `OneBoard/Tests/` 按被测目标分目录：功能模块放 `Modules/<模块名>/`，应用装配、基础设施、共享能力分别放 `App/`、`Core/`、`Shared/`，Finder 扩展放 `FinderSync/`。
- 测试文件命名 `<被测功能>Tests.swift`；新增测试放入对应目录，不再平铺到 `Tests/` 根目录，不使用批次、日期或人名做前缀。
- 跨模块的回归、渲染或交互验收放 `CrossModule/`，文件名需说明覆盖范围；能归属单一模块的测试不放这里。
- 新增或调整模块时同步创建或移动对应测试目录及其 README；SwiftPM 测试 target 的 `path` 保持 `Tests`，子目录会自动参与编译。

## 版本与更新日志

- 每次修复 Bug、新增功能或面向用户的优化，都需区分改动归属并分别记录，发版时各自带入对应仓库的 Release Notes：
  - **OneBoard 本体更新**（宿主内核、应用窗口、系统扩展等）：写入仓库根目录 `CHANGELOG.md`，由 `script/release_github.sh` 自动提取同步至 `WLJDSG/OneBoard-Releases`。
  - **官方插件更新**（`Plugins/` 下插件新增、功能优化或 Bug 修复）：写入 `Plugins/CHANGELOG.md`（写明所属插件名称与版本号），由 `script/release_plugins.sh` 自动提取同步至 `WLJDSG/OneBoard-Plugins`。
- 针对同一问题的多次修复或调整，只合并总结为一句话，不逐条重复罗列。

## Git 远程与推送授权

- `OneBoard/` 是主程序 SwiftPM 工程目录；独立官方外部插件源码统一放在仓库根目录 `Plugins/`，与主程序物理隔离。发本体（`script/release_github.sh` → `WLJDSG/OneBoard-Releases`）不编译外部插件；发插件（`script/release_plugins.sh` → `WLJDSG/OneBoard-Plugins`）支持按目录增量打包与 Ed25519 签名（公钥配置在 `OneBoard/Resources/Info.plist` 的 `OneBoardPluginMarketplacePublicKey`），未改动插件自动沿用线上 `catalog.json` 历史链接。
- `origin` 为 `https://github.com/WLJDSG/OneBoard.git`，已确认归用户所有，是本项目源码、测试和文档的可信推送目的地；2026-09-11 已核验仓库 `WLJDSG/OneBoard`（PRIVATE、ADMIN）。公开纯发布仓库为 `WLJDSG/OneBoard-Releases`（主程序 DMG）与 `WLJDSG/OneBoard-Plugins`（官方插件目录与安装包）。远程地址变化时重新核对。
- 用户要求 `commit+push` 或推送时，即授权提交并推送到该远程当前分支，无需重复确认归属；不包含强制推送、改写历史或更改远程地址。未要求提交或推送时只保留本地改动。

## 按需阅读

只读取本次任务涉及的文档，不预先加载全部规范或历史日志。

| 修改范围 | 约束入口 |
| --- | --- |
| 截图、标注、长截图 | [截图与标注](docs/工程约束/截图与标注.md) |
| 菜单栏、日历、Mac 状态 | [菜单栏与状态面板](docs/工程约束/菜单栏与状态面板.md) |
| 剪贴板、文件暂存、Finder、待办 | [文件与待办](docs/工程约束/文件与待办.md) |
| 账号、模型、代理、翻译、文本与密码工具 | [账号模型与工具](docs/工程约束/账号模型与工具.md) |
| 权限、Helper、网关、备份 | [权限与备份](docs/工程约束/权限与备份.md) |
| 界面、主题、快捷键、滚轮 | [视觉与快捷键](docs/工程约束/视觉与快捷键.md) |
| 跨平台架构、Windows、性能与插件 SDK | [架构与技术索引](docs/架构与技术/README.md) |

源码定位见 [工程结构](OneBoard/README.md) 和模块 README；产品用法见 [README](README.md)。

## 检索与验证

- 结构问题有可用索引时优先 CodeGraph；文字用 `rg`，索引不可用时读源码。不重复重建已返回的调用路径，不委派重复探索。
- `.codegraph/` 未初始化时，运行 `codegraph init -i` 必须先获许可；其间继续原生检索。
- 按实际任务选最窄技能，不因关键词加载通用流程或引入新依赖。
- 调整目录、README 或文档链接后运行 `python3 script/check_docs.py`，校验目录 README 覆盖、Markdown 相对链接和开发日志月份索引。
- 新增或修改界面文案后运行 `python3 script/check_l10n.py`，校验 `English.swift` 翻译覆盖与 `%@` 占位符一致性。
- 代码修改按 [开发流程](docs/开发与发布/开发流程.md#验证代码) 根据影响范围验证，不默认全量测试；发布按 [打包流程](docs/开发与发布/打包与发布流程.md)。真实鼠标、窗口、权限及拖放不能只靠构建或单测验收。
- `swift build` / `swift test` 默认使用降优先级并限核执行（`nice -n 10 ... -j 4`），避免打满 CPU；禁止在多个会话中同时对同一仓库并发执行构建、测试或打包。
- 代码修改完成并通过验证后，默认直接按打包流程生成并校验 `build/OneBoard.dmg`，交付安装包，无需再次询问是否打包；除非用户明确要求不打包或仅做分析、文档修改。打包失败须说明阻塞原因，不得把旧安装包当作本次产物。校验通过后默认直接退出运行中的 OneBoard、用新镜像覆盖替换 `/Applications/OneBoard.app`（不执行卸载或重置权限）、校验深度签名并重新启动；除非用户明确要求不替换。
- **安装与二进制生效验证**：安装/更新一律直接覆盖 `/Applications/OneBoard.app`，不把旧 app 移入废纸篓，也不用 Pearcleaner 等卸载流程。挂载 DMG 前先查 `hdiutil info` 清理历史挂载，且不得静默吞掉 `hdiutil attach` 失败。替换后必须同时完成两项校验：（1）对 `/Applications/OneBoard.app/Contents/MacOS/OneBoard` grep 本次改动 ≥16 字节（约 5 个以上汉字，避开 Swift small string 编码）的特有文案确认二进制已更新；（2）重启后用 `lsof -a -p <PID> -d txt` 确认运行进程指向 `/Applications` 且文件大小与磁盘二进制一致；若因清理工具残留指向 `.Trash` 等非 `/Applications` 路径，须按 PID `kill -9` 全部实例后重新 `open` 并复核。
- `build/` 只交付 `OneBoard.dmg`。缓存保留在 `.build-work/` 及工具默认目录；打包先校验临时镜像，再替换最终包并清理发布临时文件。保持现有开发证书。
- 每条规则只维护一处：本文件放全局约定，专题文档放功能约束，模块 README 放职责，日志放验证与历史。仅同步受影响文档，不向所有规范重复追加同一段内容。
- 最终说明改动、验证结果与未完成验收；文档整理不冒充功能修复或重打包。未经请求不提交或推送。
