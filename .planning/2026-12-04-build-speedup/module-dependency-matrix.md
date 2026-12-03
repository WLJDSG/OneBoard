# C1 · OneBoardKit 模块依赖矩阵

扫描日期 2026-12-04，对应 `.planning/2026-12-04-build-speedup/plan.md` 批次 C 的第一步。
**只做矩阵，不动代码**；结论是「现在还不能拆 target」，理由见第 4 节。

## 1. 口径

`OneBoardKit` 是单 target，内部没有 `import` 可依据，所以按**符号归属**反推依赖：

1. 遍历 `App`、`Core/Database`、`Core/Theme`、`Shared`、`Modules`（排除 `Modules/AIModels/ProxyRuntime`、`Modules/NetworkCapture/Runtime`，它们不进 target），按最长前缀把文件归属到业务模块。
2. 收集文件顶层的 `struct / enum / class / actor / protocol` 声明，建立「符号 → 模块」映射；同名多处声明的 9 个符号丢弃（见第 5 节）。
3. 引用判定要求类型用法上下文：`Sym(`、`Sym.`、`Sym<`、`Sym{`、`: Sym`、`[Sym]`、`-> Sym`，并排除 `Event`、`State`、`Action` 等 34 个泛用名，避免局部变量与系统类型制造假边。
4. 在聚合出的有向图上跑 Tarjan 求强连通分量。

规模：**31 个业务模块 / 312 个文件 / 78,927 行 / 932 个可用符号 / 208 条依赖边**。

## 2. 连接度总表

按被依赖数降序。「出边」= 它依赖多少个别的模块，「入边」= 多少个模块依赖它。

| 模块 | 文件 | 行 | 出边 | 入边 |
| --- | ---: | ---: | ---: | ---: |
| `Core/Theme` | 8 | 1077 | 2 | 25 |
| `Core/Database` | 10 | 478 | 5 | 14 |
| `Shared/Permissions` | 4 | 1124 | 8 | 14 |
| `Modules/Screenshot` | 31 | 10146 | 13 | 13 |
| `Modules/AIModels` | 30 | 9582 | 10 | 12 |
| `Modules/TextTools` | 20 | 4129 | 5 | 10 |
| `App` | 6 | 1604 | 26 | 9 |
| `Shared/UI` | 4 | 728 | 2 | 8 |
| `Shared/Widgets` | 2 | 629 | 7 | 8 |
| `Modules/GeminiAccounts` | 14 | 5044 | 6 | 7 |
| `Modules/Todo` | 12 | 2733 | 7 | 7 |
| `Modules/Calendar` | 8 | 1381 | 4 | 6 |
| `Modules/CodexAccounts` | 17 | 2775 | 6 | 6 |
| `Shared/Shortcuts` | 7 | 1981 | 10 | 6 |
| `Shared/MenuBar` | 5 | 2607 | 22 | 6 |
| `Shared/WindowManagement` | 2 | 171 | 0 | 5 |
| `Modules/Clipboard` | 16 | 2853 | 6 | 5 |
| `Modules/WorkBuddyAccounts` | 9 | 2110 | 6 | 5 |
| `Shared/InteractionRuntime` | 1 | 351 | 7 | 5 |
| `Modules/Launcher` | 21 | 8624 | 14 | 5 |
| `Modules/Gateway` | 15 | 1657 | 3 | 4 |
| `Modules/ScreenRecording` | 6 | 2322 | 3 | 4 |
| `Modules/DeepSeekAccounts` | 4 | 763 | 5 | 4 |
| `Modules/SystemStatus` | 7 | 1883 | 6 | 4 |
| `Shared/FileIntegration` | 2 | 276 | 1 | 3 |
| `Modules/NetworkCapture` | 20 | 4370 | 5 | 3 |
| `Modules/CloudSync` | 7 | 1182 | 7 | 3 |
| `Shared/Services` | 1 | 108 | 0 | 2 |
| `Modules/MouseScrolling` | 3 | 801 | 3 | 2 |
| `Modules/FileStaging` | 13 | 3902 | 7 | 2 |
| `Modules/Updates` | 7 | 1536 | 2 | 1 |

读法：`Core/Theme` 被 25 个模块引用、自己只依赖 2 个，是天然的底层 target；`Shared/MenuBar` 出边 22，是最大的"装配层"。

## 3. 循环依赖：29 个单元同属一个大 SCC

Tarjan 只有两个分量，其中一个包含 29 个单元（除 `Modules/Updates` 的 ViewModels/Views 自环外，全在这里）：

```
App, Core/Database, Core/Theme, Modules/{AIModels, Calendar, Clipboard, CloudSync,
CodexAccounts, DeepSeekAccounts, FileStaging, Gateway, GeminiAccounts, Launcher,
MouseScrolling, NetworkCapture, ScreenRecording, Screenshot, SystemStatus, TextTools,
Todo, Updates, WorkBuddyAccounts},
Shared/{FileIntegration, InteractionRuntime, MenuBar, Permissions, Shortcuts, UI, Widgets}
```

组内引用 818 次。**这意味着按 `Modules/*` 直接拆 target 会立刻编译失败**，因为 SwiftPM 不允许 target 间循环依赖。

### 3.1 环是由 5 类「注册中心反向依赖」造成的

这些模块本身职责是"聚合"，它们反向引用了各业务模块的具体类型，把本该单向的边拉成环：

| 反向依赖 | 具体符号（节选） | 为什么产生 |
| --- | --- | --- |
| `Shared/MenuBar` → 22 个模块 | `GatewaySwitcherPanelView`、`AIModelSwitcherViewModel`、`ScreenshotHistoryStore`、`LaunchAtLogin` 等 | 菜单栏浮窗直接 `switch` 到各模块窗口与设置页 |
| `Shared/Shortcuts` → 8 个模块 | `LauncherCoordinator`、`TextToolsWindowManager`、`ScreenshotViewModel`、`CalendarPanelWindowManager`、`MacStatusWindowManager`、`TodoListViewModel`、`ScreenRecordingOverlayController` | 快捷键注册表硬编码了每个模块的 window manager |
| `Shared/Permissions` → 6 个模块 + App | `TodoListViewModel`、`CloudSyncViewModel`、`ICloudBackupStore`、`TextToolError`、`AppleCalendarSyncService`、`GatewayService`、`SettingsWindowManager` | 权限引导页直接打开对应模块的授权入口 |
| `Core/Database` → 5 个模块 | `CryptoKeyStore`、`LauncherStore`、`CaptureRepository`、`AIUsageStore`、`ClipboardTemplateStore` | 迁移与 `Database` 门面持有各模块 store 的具体类型 |
| `Shared/Widgets` → 5 个模块 | `CalendarCountdown`、`ChineseCalendarInfo`、`DeviceBatterySnapshot`、`MacStatusModel` | 小组件桥接复用模块内的快照类型 |

另外两条单符号边也要一并处理：

- `Core/Theme → App`：`SettingsTab`（主题层不该知道设置页枚举）。
- `Modules/Updates → App`：`AppDelegate`（更新检查回调握住了 App 生命周期）。
- `Shared/UI → Modules/AIModels`：`AIClient`、`AIProviderProfile`（UI 组件里放了 AI 供应商品牌图标）。
- `Shared/InteractionRuntime → App / Modules/MouseScrolling`：`AppDelegate`、`SettingsWindowManager`、`MouseScrollService`。

### 3.2 三组「真双向」，不能靠解注册中心消除

| 双向对 | 方向 A | 方向 B | 处理建议 |
| --- | --- | --- | --- |
| Calendar ↔ Todo | `TodoItem`、`TodoListViewModel`、`AppleRemindersSyncService`（11 个） | `CalendarGrid`、`CalendarDay`、`CalendarPanelWindowManager`（4 个） | 合成一个 `OneBoardPlanning` target，或把 `CalendarGrid` 抽成纯值类型放底层 |
| Screenshot ↔ ScreenRecording | `RecordingTrimService`、`VideoTrimTrackView`、`RecordingGIFExporter`（5 个） | `ScreenshotHistoryStore`、`ScreenshotWindowCandidate`、`AcrylicVisualEffectView`（4 个） | 同上：合成 `OneBoardCapture` target 最省事 |
| AIModels ↔ 各 Accounts | `CodexAccountStore`、`GeminiAccountViewModel`、`DeepSeekAccountStore`、`WorkBuddyAccountStore`（14/6/5/6 个） | `AIProviderStore`、`AIUsageStore`、`AIUnifiedQuotaBarRow`（9/4/2 个） | 账号模块与 AI 供应商强绑定，应合并为 `OneBoardAIModels`，不要拆成 5 个 target |

## 4. 结论：C1 第二步现在动手会卡住

`plan.md` 原本的顺序是「矩阵 → 拆 2~3 个叶子（TextTools / Todo / Calendar）→ 继续」。矩阵出来后这个候选不成立：

- `Modules/TextTools`：出边 5（依赖 `AIModels`、`Screenshot`、`Permissions`、`Database`、`Theme`），被 `App`、`Shared/MenuBar`、`Shared/Shortcuts`、`Modules/Launcher`、`Clipboard`、`NetworkCapture` 依赖，**不是叶子**。
- `Modules/Todo`：与 `Calendar` 真双向，且被 `Shared/Permissions`、`Shared/Shortcuts` 反向依赖。
- `Modules/Calendar`：同上。
- 真正出边最少的 `Modules/Updates`（出 2）也有一条 `Updates → App(AppDelegate)`，拆出来要先解这条边。

所以 C1 的下一步不是拆 target，而是**解环**。建议按收益/风险排：

### 4.1 第一优先：抽 `OneBoardUI`（收益最大、风险最低）

把 `Core/Theme`（8 文件）+ `Shared/UI`（4 文件）合成一个 target。

- 前置：把 `Core/Theme → App(SettingsTab)` 这条边剪掉——`SettingsPalette`/`InterfaceMetrics` 不应感知设置页枚举，把需要 `SettingsTab` 的那处移到 `App` 或改用字符串/协议。
- 前置：把 `Shared/UI → Modules/AIModels(AIClient/AIProviderProfile)` 的两处品牌图标改成传入 `vendor` 值，不直接引用 AI 模型层。
- 收益：被 25 个模块引用，之后主题与设计令牌的改动不再触发整个 Kit 重编（当前改 `SettingsPalette` 就是 100 秒）。

### 4.2 第二优先：给注册中心定协议（解 5 类反向边）

按"改一个文件就能解一条边"的顺序做：

1. `Core/Theme → App`：删 `SettingsTab` 引用（同上，随 UI 拆分一起做）。
2. `Modules/Updates → App`：`AppDelegate` 改注入 `() -> Void` 回调或 `NSApplicationDelegate` 协议。
3. `Shared/Widgets`：把 `CalendarCountdown`、`MacStatusModel` 等快照类型下沉到 `Core` 或独立的 `WidgetShared`，Widget 只读 DTO。
4. `Core/Database`：`Database` 门面不再持有 `LauncherStore`/`CaptureRepository`/`AIUsageStore` 等具体 store，改为各模块自建 store、只共享 `Database` 句柄与迁移注册协议。
5. `Shared/Permissions`：权限页从"打开具体模块的授权入口"改为"模块注册一个 `PermissionGuideProviding` 实现"。
6. `Shared/Shortcuts`：`ShortcutRegistry` 改为各模块启动时自行注册 `() -> Void` 动作与标题，不再硬编码 window manager。
7. `Shared/MenuBar`：同上，浮窗通过注册表拿到"面板构建闭包"，不直接 `switch` 到 22 个模块的具体类型。

第 1~3 条各是几行到几十行；第 4~7 条是真正的重构（每条约 100~300 行），建议一次只做一条，做完编译 + 打包 + 功能抽查。

### 4.3 之后的拆分顺序（解环完成后）

1. `OneBoardUI`（Theme + UI）——立即可拆。
2. `OneBoardDatabase`（Core/Database + Migrations）——需先完成 4.2 第 4 条。
3. `OneBoardCapture`（Screenshot + ScreenRecording）——两者真双向，合并后拆。
4. `OneBoardPlanning`（Calendar + Todo）——同上。
5. `OneBoardAIModels`（AIModels + 4 个 Accounts）——体量最大，放最后。
6. 剩余叶子：`Updates`、`Gateway`、`MouseScrolling`、`CloudSync`、`FileStaging`、`SystemStatus`、`NetworkCapture`、`Clipboard`、`Launcher`、`TextTools`。

预期收益仍按 `plan.md`：参与重编的文件数下降，热路径从 104 s 降到 15~30 s 级，但**模块内部仍是 WMO**，不会消失。

## 5. 已知误差

- 同名冲突丢弃的 9 个符号：`Action`、`CacheKey`、`CodingKeys`、`Columns`、`Coordinator`、`PendingAuthorization`、`Sample`、`ScrollRegion`、`State`。它们在多个模块各有一份定义，本次不计入任何边；数量级不影响结论（208 条边里最多漏 9 条）。
- 泛用名（`Event`、`State`、`Session`、`Route` 等 34 个）主动忽略，宁可漏边也不造假边。
- 只统计**类型级**依赖。模块间通过全局函数、常量、`Notification.Name` 的耦合没有计入，实际耦合度只会比这张表更高，不会更低。

## 6. 复现方式

```bash
cd <repo>
python3 script/analyze_module_graph.py
```

输出终端摘要，并把完整图（`edges`、`edgeSyms`、`cycles`）写到 `.build-work/module-graph.json`，解环后重跑即可对比「哪些边没了、SCC 是否变小」。
