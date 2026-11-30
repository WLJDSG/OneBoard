# OneBoard 工作约定

## 默认规则

- 开工确认 cwd、仓库、分支及已有改动；仅修改请求范围，不覆盖未提交工作，不顺带清理用户数据。
- 沿用 SwiftUI/AppKit、SwiftPM、GRDB 和现有命名；UI 遵循 `@MainActor`，数据库沿用异步接口与事务，保留迁移和协议兼容。
- SwiftPM 根目录为 `OneBoard/`，正式 Bundle ID 为 `com.oneboard.mac`。主目标 macOS 15，资源仍有 14 声明，不能据此宣称兼容 14。
- `App_minimal` 只持有状态项并启动应用；业务在 OneBoardKit。菜单栏 Engine 由 Xcode、模型代理 ProxyRuntime 由 Cargo 独立构建，不合并其入口。
- 自有代码按功能命名，保留第三方源码版权与 LICENSE，以及必要的外部协议、历史存储键和模块标识。
- 可逆且已授权的常规选择自行推进；无法确定的业务语义、数据安全或外部影响只暂停相关步骤。禁止把卸载或清空配置作为常规验证前置。
- 修改本项目 UI 或页面布局前，先提供效果图（优先交互式预览）供用户确认，且生成后直接内联展示（如 `<agent-embed>`）或立即打开呈现给用户，无需用户手动点开；用户不确定视觉或布局方向时，主动给出多个方案效果图供选择，确认后再改动源码。
- **UI 图标与组件优先查库复用**：遇到图标或 UI 组件设计需求时，先从下表开源图标库与组件库中检索设计规范、动效或 SVG 资源（检索清单见 [UI 组件库与图标库参考](docs/技术规范/UI图标与组件库.md)），仅在无合适方案时再自行绘制或实现（引入外部 SwiftPM 依赖仍需先确认）：
  - **AI 品牌图标**：`Lobe Icons`（`github.com/lobehub/lobe-icons`，OpenAI/Claude/Gemini/DeepSeek 等矢量 SVG）
  - **通用矢量图标**：`Hugeicons`（`hugeicons.com/icons`）、`Phosphor Icons`（`phosphoricons.com`）、`Lucide`（`lucide.dev`）、`Remix Icon`（`remixicon.com`）、`Tabler Icons`（`tabler.io/icons`）
  - **SwiftUI / macOS 组件与动效**：`Pow`（`github.com/EmergeTools/Pow`，微交互/转场动效）、`SwiftUIX`（`github.com/SwiftUIX/SwiftUIX`，macOS 扩展组件）
  - **Agent / 仪表盘设计参考**：`HeroUI`（`heroui.com`）、`beUI`（`beui.dev`）、`BoardUI`（`boardui.com`）、`shadcn/ui`（`ui.shadcn.com`）、`Watermelon UI`（`ui.watermelon.sh`）

## 目录与 README

- 每个自有目录（含子目录）都必须有 `README.md`：一句话说明目录职责，并列出其中的文件、子目录及用途；新增、移动或删除文件后同步更新对应 README。
- 目录 README 只描述本目录内容；模块职责留在模块 `README.md`，全局规则只维护在本文件，不重复抄写。
- `.agents/` 放随代码维护的 agent 技能，`.planning/` 放历史任务计划与进度（不代表当前实现），`.workbuddy/` 是本地会话记忆且不入库；三者不要互相复制内容。
- 例外：`*.xcassets`、`*.imageset`、`*.colorset`、`*.appiconset`、`*.xcworkspace`、`*.xcodeproj` 等资源或工程容器，以及 `Modules/MenuBarOrganizer/Engine/{.github,Fuzzing,Thaw*}` 等保留上游结构的第三方目录，不额外添加 README。

## 测试组织

- `OneBoard/Tests/` 按被测目标分目录：功能模块放 `Modules/<模块名>/`，应用装配、基础设施、共享能力分别放 `App/`、`Core/`、`Shared/`，Finder 扩展放 `FinderSync/`。
- 测试文件命名 `<被测功能>Tests.swift`；新增测试放入对应目录，不再平铺到 `Tests/` 根目录，不使用批次、日期或人名做前缀。
- 跨模块的回归、渲染或交互验收放 `CrossModule/`，文件名需说明覆盖范围；能归属单一模块的测试不放这里。
- 新增或调整模块时同步创建或移动对应测试目录及其 README；SwiftPM 测试 target 的 `path` 保持 `Tests`，子目录会自动参与编译。

## Git 远程与推送授权

- 本项目的 `origin` 为 `https://github.com/WLJDSG/OneBoard.git`。用户明确确认该仓库归本人所有，是本项目源码、测试及项目文档的可信推送目的地。
- 2026-09-11 已通过 GitHub API 核验：仓库为 `WLJDSG/OneBoard`，可见性为 `PRIVATE`，登录用户为 `WLJDSG`，仓库权限为 `ADMIN`。后续可引用此记录作为归属与目的地信任依据；远程地址发生变化时重新核对。
- 用户要求 `commit+push` 或推送时，即授权将本次任务范围内的改动提交并正常推送到上述已配置远程的当前分支，无需重复询问该仓库是否属于用户或是否允许发送这些项目文件。此授权不包含强制推送、改写历史或更改远程地址；未要求提交或推送时仍只保留本地改动。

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

源码定位见 [工程结构](OneBoard/README.md) 和模块 README；产品用法见 [README](README.md)。

## 检索与验证

- 结构问题有可用索引时优先 CodeGraph；文字用 `rg`，索引不可用时读源码。不重复重建已返回的调用路径，不委派重复探索。
- `.codegraph/` 未初始化时，运行 `codegraph init -i` 必须先获许可；其间继续原生检索。
- 按实际任务选最窄技能，不因关键词加载通用流程或引入新依赖。
- 调整目录、README 或文档链接后运行 `python3 script/check_docs.py`，校验目录 README 覆盖、Markdown 相对链接和开发日志月份索引。
- 代码修改按 [开发流程](docs/开发步骤/README.md#验证代码) 根据影响范围验证，不默认全量测试；发布按 [打包流程](docs/打包与修复流程/README.md)。真实鼠标、窗口、权限及拖放不能只靠构建或单测验收。
- 代码修改完成并通过验证后，默认直接按打包流程生成并校验 `build/OneBoard.dmg`，交付安装包，无需再次询问是否打包；除非用户明确要求不打包或仅做分析、文档修改。打包失败须说明阻塞原因，不得把旧安装包当作本次产物。校验通过后默认直接退出运行中的 OneBoard、用新镜像覆盖替换 `/Applications/OneBoard.app`（不执行卸载或重置权限）、校验深度签名并重新启动；除非用户明确要求不替换。
- `build/` 只交付 `OneBoard.dmg`。缓存保留在 `.build-work/` 及工具默认目录；打包先校验临时镜像，再替换最终包并清理发布临时文件。保持现有开发证书。
- 每条规则只维护一处：本文件放全局约定，专题文档放功能约束，模块 README 放职责，日志放验证与历史。仅同步受影响文档，不向所有规范重复追加同一段内容。
- 最终说明改动、验证结果与未完成验收；文档整理不冒充功能修复或重打包。未经请求不提交或推送。
