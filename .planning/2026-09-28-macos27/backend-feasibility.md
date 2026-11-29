# macOS 27 后端可行性调查（迭代 4）

## 当前问题与新证据

前述“公开 Thaw 新后端源码不可取得”只限制直接升级 Thaw，不能推出无法自行适配。2026-09-28 新查到两个可读实现：

- Hidden Bar `v1.11.1`，commit `2bf99b3f296ee3eeabd9abbcb5db799a8824595b`，MIT。通过 AXExtrasMenuBar 扫描位置，通过 MBAssessmentModeAssertion 的系统项/应用 bundle allow-list 隐藏。主仓库发布说明承认同一应用多个图标只能整体隐藏，系统项保持可见及私有 API 依赖。
- Ice 2 `main`，当前远端 commit `1afd4e91ff5826ddc8631e36cc120f4bb41a4067`，GPL-3.0。NativeMenuBarPolicy 使用 bundle/system 身份，不伪造 CGWindowID；独立偏好记录与旧 profile 映射，冲突采用更可见分区。文档明确关闭独立 Ice Bar、逐图标搜索/临时显现；无物理排序、使用应用图标占位，故不能作为 OneBoard 原功能等价替换。
- MenuBarHider README 也是一手线索，公开说明 assessment 模式会影响通知中心，额外系统项卸载会改变系统设置；尚未下载其源码，不将 README 视为本机运行证据。

源码只存 `.build-work/macos27-validation/backend-research/` 供研究，无安装、依赖升级或并入产品。`sources.json` 记录固定提交重取比较与摘要。

## 当前 OneBoard 约束

`MenuBarItem` 依赖真实 CGWindowID，liveBounds、移动校验和 imageCache 使用它；`OneBoardThawRuntime` 注入主状态项并创建 AppState，设置页直接消费同一 itemManager。不能把 AX 节点序号当窗口 ID 塞进旧引擎。需独立身份与后端能力模型；先证明身份/几何，再研究移动、点击和截图。主图标、旧分区/顺序及权限语义都需保留。仅 bundle 隐藏不是“全功能兼容”。

## 本机只读探针（已执行）

源文件及完整日志：`.build-work/macos27-validation/backend-research/capability-probe.{m,log}`。
使用 `clang -fobjc-arc -Wall -Wextra -Werror` 编译并运行；退出 0。

- OS 27.0 build 26A428；MenuBarClientCore 能 dlopen，配置初始化、激活、释放三个 selector 存在。
- 当前上下文已有辅助功能权限，探针不提示权限、不改授权。
- 55 个 app bundle 的 AXExtrasMenuBar 查询中得到 6 个 bar、12 个子项；12 个可读 position/size，0 个声明 position 可写，7 个提供 AXPress，5 个查询出现其他错误。
- 主菜单层有 2 个窗口。此数值不能推断为 2 个状态项，也没有证明窗口与 AX 项对应。
- 运行时能看到 MBMenuBarItemManager 和 setItems 等 selector；其用途、调用权限、是否只作用于客户端自有项均未验证，不能据名字直接调用或认定可操纵其他应用。
- 探针没有构造/激活 assertion，没有 AXSet/AXPress，没有注入事件、创建状态项、改默认配置、隐藏或排序。

## 尚未证明

AX 项完整性、稳定逐项身份、实际显示坐标及重复项消歧；assertion 是否成功与副作用；逐图标分组/排序、单项点击及原生菜单跟踪；准确预览；退出/崩溃/睡眠/多屏恢复。只读接口存在不能作为这些功能通过。

当时下一步等待 ChatGPT 实验计划；用户于2026-10-01取消这项依赖，后续由Codex自行推进。产品兼容保护保留，旧探针证据仍作历史记录。

## P1–P3 完成记录

已完成同一进程双快照（v2）、来源固定提交与许可校验、能力矩阵及离线语义检查。12 项 research-only 用例通过，未调用任何隐藏/移动操作。产品与工具/安装包共 11,345 个事前记录文件摘要无变化。完整报告在 `.build-work/macos27-validation/backend-research/feasibility.md`；上述初始分进程样本只作历史证据。

- app: unique current-session metadata candidates=3, unresolved before records=9; no persistent identity claim
- agent: unique current-session metadata candidates=3, unresolved before records=12; no persistent identity claim

- 迭代 5：两项研究辅助器缺陷实际复现后修正，18 项离线用例通过；v3c 限定拓扑实验每次 14 观察行/10 AX 相等引用，显式报告深度及菜单排除；跨路径候选仍为 0。v3/v3b 的探针问题与额外修正运行完整保留，不能据此判定系统不支持。下一假设是只读核对 v2/v3c 的 agent 发现前置条件差异。产品及安装包 11,345 文件无变更/新增/移除。详见 `.build-work/macos27-validation/backend-research/identity-corroboration.md`。

## 2026-10-02 当前接入与实际操作证据

- `prk-bin`现在公开，1.0.0发布于2026-10-01T19:54:44Z；旧0.0.47仍不可取。最新官方许可在发布后第一年限定用于Thaw Apps，不能直接复用到OneBoard；本轮只读取公开清单/许可，没有下载、分析或接入该二进制。
- 独立AppKit夹具的三个同图案状态项，按AXIdentifier逐项点击准确；真实Command拖动交换 `[2,1,0]→[1,2,0]`，再恢复原顺序/坐标，点击计数无新增。只操作三个连续自有项，不伪造CGWindowID。
- 原样MIT Hidden Bar shim的短时按应用排除实际有效：86×24pt屏幕区域三个菱形全部消失，invalidate后全部恢复。每项亮色像素111→0→111，恢复前后PNG摘要相同。其他87个运行应用Bundle及64个系统项保持在允许名单；研究进程正常退出，无残留。
- AX frame/isVisible仍保持旧值，系统hit test在隐藏时残留1/3或2/3命中。不能仅以这些属性判断显示；原始AX未通过记录与后续屏幕证据分别保留。
- 以上证明受控应用的移动/点击/恢复和按应用隐藏。完整第三方/系统身份、同应用逐项隐藏、预览、控制进程异常退出、持久化/跨屏/睡眠仍未验证。正式产品guard与包48a60507未变。

完整来源、原始门禁拒绝、实机记录在 `.build-work/macos27-validation/backend-current-20261002/report.md`。其提出的独立进程退出恢复已在下一阶段执行，见下文；不重复已通过移动用例。

## 独立控制器生命周期通过

2026-10-02分离StatusOwner与VisibilityController执行一次双案例。owner95353始终存活；控制器95356正常invalidate/退出0，95374异常SIGKILL/退出-9后，均在实际屏幕中观察3个自有菱形→0→3，原三个Identifier和frame保留。正常案例解码像素43个通道差1/255、图案各项111像素保持；异常案例前后图像及解码像素完全一致。没有重启owner制造恢复。

owner最终正常退出0，状态项清空，无研究进程残留；正式OneBoard93843、包48a60507及原快捷键/上次工具未变。此项闭合受控原生路线的正常/异常控制器退出恢复，不闭合产品宿主集成、逐项隐藏、第三方/系统身份、预览、睡眠或跨屏。下一步优先逐项能力与真实身份/预览映射。证据 `.build-work/macos27-validation/backend-lifecycle-20261002/report.md`、`acceptance.json`；原始执行与图像差异均保留。

## 真实系统叶子与预览路径

2026-10-02限定当前五个应用的extras bar一次双快照：正式OneBoard三项Identifier/边界/实际中心命中稳定；微信与输入法各一项但Identifier unsupported，不能据位置序号持久化。系统宿主为MenuBarAgent618而非ControlCenter46164。只展开其五个AXGroup包裹，实际深度2的五个AXMenuBarItem全部有标准标识：bluetooth/wifi/battery/controlcenter/clock，无截断；只读取动作元数据，未执行系统点击。

正式OneBoard主图标/日历/MacStatus的可见原生裁剪均有精确owner及Identifier命中验证，48×48、48×48、92×48px，全部2x。只给MacStatus追加双采样，实际内容1K/s、4K/s→6K/s、51K/s的变化被完整取得。此为可见裁剪路线，隐藏/完整动态缓存未接受。

另用无autosaveName/AXIdentifier的三同图案夹具验证会话引用身份：两次执行都按CFEqual保留身份，Command交换/原序恢复正确。第一次恢复时额外按钮动作1次；加动作事件记录的诊断未复现，不改产品输入事件，不宣布修复。无额外点击交互门槛仍OPEN。会话相等类不写成窗口ID或持久序号。

完整记录 `.build-work/macos27-validation/backend-identity-preview-20261002/report.md`、`acceptance.json`。夹具正常退出/状态项移除，正式93843与包48a60507未变。下一步围绕该额外点击做有界输入溯源，并据已确认叶子路径设计独立AX后端身份/捕获模型；不重复接受项，不以按应用隐藏缩小完整功能目标。


2026-10-02 独立原型进展：NativeMenuBarCatalog/Preview实现隔离代码，不并入产品。首轮launchDate缺失漏四owner/只4项实际退出4；改kernel启动epoch。次轮完整11项但旧固定10断言退出4，当前多audiovideo系统叶子，改动态断言。最终6owner/21nodes/11stableUUID/6system+3own+2anonymous，9unique persistent keys，旧epoch拒绝且partial keys全部抑制。自有三项新目录裁剪精确前后epoch+CFEqual hit，2x图片已查看。新匿名夹具1717/exit0，新目录四阶段3UUID均按引用稳定，交换恢复/计数1,1,1通过。63tap事件含46marked+17unmarked move、0unmarked button，未知源不归因。此前99196诊断46allmarked正常，首次extra-click rootcause仍未知/门槛OPEN，无产品eventflag修复。独立原型不等于宿主/全功能兼容。报告native-backend-prototype-20261002/report.md。
当前另构建DMG39e67c5/UUID51547187/1141archive内部签名校验通过，但相对工作区4内容不同；原安装仍93843/UUID002CCD29。本轮未覆盖包/安装或编辑正式源，保留正在变化的工作区。不能沿用48a60507作为当前build路径摘要。goal active/progress，阻塞审计0；全14模块与完整27引擎目标不缩减。

2026-10-02 同轮追加：新目录RemovalFixture2276/exit0，实际3→2→3→0，完整快照退休旧UUID/存活两UUID不变/同图案重建获新UUID/最终全部不可解析，通过。0输入/动作，清理自有项。下一步受控单项AX动作与超时未知结果避免重复，再宿主整合；完整14模块/27引擎仍active，不关闭extra-click或其他未验收项。

2026-10-02 单项动作进展：NativeMenuBarActivator独立实现活引用/epoch/精确hit、gesture绑定/重复抑制、未知结果门禁/独立观察对账、advertised动作选择，未改产品。按钮owner2923/controller2939正常0，实际slowPress-25204且迟到回调完成，最后每项1次，9调用中的重复/冲突/错误epoch/陌生ID/未知新gesture均未提交。系统ControlCenter真实AXPress打开/独立close恢复，only selected window22655截图已查看。最终原生NSMenu owner4013/controller4015，API-25204但真实tracking/window22702打开1/关闭1，重复未重发，Timer正常关闭，owner项清理/exit0。当前菜单仅advertisePress；ShowMenu分支仅5策略用例，实机仍缺。原始初版press source快照保留，不混用阶段版本。报告backend-activation-20261002/report.md。原drag额外click未根因/未修复；全14模块/27后台与用户实际验收仍OPEN。Formal93843/原设置保持，本轮不编辑正式源、不换包；current39e67c5仍非前次已安装002CCD29构建。progress/audit0，goal active。下一步popup反应观察与unknown生命周期退休，然后完整宿主集成。

2026-10-02 independent reaction/identity progress: real controlled popup observation reconciled AX -25204 and suppressed duplicate gestures; stale epoch, incomplete snapshots, changed owner roster and real owner exit did not imply closure. Lifecycle regression reproduced AX slot reuse after removal; unique known identifier resolution and action-time identifier validation fixed the controlled run. Removed item retired, surviving IDs stable, replacement new ID and owner-exit pending operation retired. Anonymous observed topology change retired generations; unobserved same-count replacement and anonymous pending-outcome policy remain OPEN. Fresh catalog derives formal owner from bundle/path instead of stale PID; complete 11 items/9 persistent/2 anonymous stable across snapshots, stale/partial persistence checks passed. Research outside shipping source; original extra-click and full organizer/14-module gates remain OPEN. Evidence: backend-reaction-20261002/report.md.

2026-10-03 native anonymous pending outcome progress: real same-count replacement retained3 UUIDs and individual owner CG window metadata was empty; no actions in that probe, same-count identity still OPEN. Reproduced anonymous generation retirement incorrectly clearing AX -25204 outcome (red exit7/pending0). Store pending owner lifetime and unique-known-ID retirement eligibility; anonymous/duplicate-ID unresolved outcomes gate that owner across generation changes until independent observation or real owner exit. Green actual2 callbacks, peer no submission, wrong ack rejected, exact ack and old gesture suppression; actual known lifecycle and real NSMenu reaction adjacent regressions passed. Two-owner test proved owner-specific blocking and retirement, not a global block. All controlled owners exited0/no remaining fixture; no generated input events; no product source/package edits. Evidence backend-anonymous-outcome-20261002/report.md, acceptance.json. Formal live PID17680 / UUID: BDC608EE-8AF3-3631-A16F-80D00D226336 (arm64) /Applications/OneBoard.app/Contents/MacOS/OneBoard; live DMG6b9a5e8083a5b4e02d48b704ad35fe210e4d879182749d1f3ed15193316d6490 differs from earlier recorded artifact and is not rebound by this work. Full14 module/UI/macOS27 engine integration, same-count identity, per-item hide/order/preview and extra-click gates remain OPEN. Progress/audit0, goalACTIVE.


2026-10-03 原型补充：自有三项同数量重建时，根/extras通知注册成功，叶子通知全返回 -25207；1.2秒无事件，引用仍 CFEqual，不能以此证明匿名项身份。原型采用单调 owner/identifier 歧义历史，待确认动作的唯一性资格按提交时基线与之后歧义版本共同核对；owner 元数据未知保留引用和历史，仅确认退出/换代退休。三条遗漏路径的 red/green 和当前版独立复核见 backend-identifier-downgrade-20261003/，故障注入与真实回调分开；正式产品未接入。匿名身份、逐项隐藏/排序/预览、动作反应关联、首次额外点击、宿主整合及多显示器/睡眠仍开放。


2026-10-03 有限宿主元数据：本机SDK AppKit.tbd有NSStatusItemHost类及相关Swift扩展导出，公开Headers/Modules无目标声明。前两版Swift元数据探针的编译/桥接失败保留，不能据此判类不存在；最终纯Objective-C禁止激活探针PID28939/exit0确认NSObject子类与87实例/3类方法。persistentIdentifier、allHosts、priority、systemInsertOrder及requestVisibility:isTemporary:completionHandler:签名存在；只复制类/方法/属性元数据，不调用getter/action、不创建状态项、不读取外部实例或屏幕、不接入正式产品。下一有限问题是合适桌面会话下只读allHosts是否包含foreign hosts、匿名ID能否关联AX并跨同数量替换区分；API存在不是可用或稳定性的证据。证据host-metadata-20261003/。

2026-10-03 host-read/host-owner范围负结果：readonly standalone allHosts空；3对象owner PID35109的baseline/after-create/after-remove与持有窗口内独立observer均空数组。准确3创建/3移除、exit0及token/PID/同Foundation uptime时间窗通过；原Python is True与C表达式JSON整数1分类不符保留原结果、离线更正，无第二次实机。自有类实际为NSKVONotifying_NSSceneStatusItem，公开button/window存在但未截图/动作，不接受稳定身份或进程范围归因。无显式autosave/现有配置读写，自动AppKit存储不排除。原型未接入正式源。下一窄方向检查自有NSSceneStatusItem元数据及能关联单项的身份；完整隐藏/排序/预览、反应/unknown/extra-click/宿主整合仍OPEN。


2026-10-04 精确自有 scene 生命周期出现正结果：封存研究构建 d1314ef7，由 root 执行唯一 run5fe22eac（owner41385），2.112 秒正常退出、无信号/强制终止；4创建/4精确引用移除、6次受控 NSString ivar 读取。首组三UUID唯一；同数量替换后两个保留UUID不变、替代项UUID不同。独立9来源摘要/11原始条件复核通过。结论仅是本机这次自有对象生命周期区分，不接受 foreign、持久身份或 shipping ABI/集成。下一步新namespace准备自然AX字段与同阶段UUID对应试验，禁止人工注入UUID或按索引配对；不重跑旧生命周期或空allHosts来冒充进展。
