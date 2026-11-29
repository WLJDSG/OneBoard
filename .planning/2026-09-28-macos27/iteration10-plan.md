# C2C iteration10：角色/响应所有者与一个子层级

状态 PLAN_RECEIVED，尚未执行。iteration9 ACCEPTED_FOR_OBSERVED_LIVE_SCOPE，完整output18和实际confirmation/raw/source/report/protection经独立审阅；整体OPEN。

R=.build-work/macos27-validation/backend-research。

## 澄清与前提
- i9只证明两个返回occurrence各自不等于root，没测彼此是否同一引用。contextual-acquisition.md已修正“distinct”歧义，不重跑i9。
- **复用已有真实用户确认** contextual-acquisition-confirmation.json（实际回复“已解锁，并停留在桌面”，执行者观察收到10:38:15UTC，原平台timestamp未暴露）；不要重问、不要改写时间。用户报告不保证永久state，新进程fresh runtime gate；明确blocker/contradiction立即停止，无poll/状态操控/第二次launch。
- 重新解析当前唯一MenuBarAgent和generation，重新采集refs，不能复用旧PID/labels/数组位置作为身份。

## P1 新文件
immediate-topology-probe.m、run-immediate-topology.py、test_immediate_topology.py。基于已接受context/eligibility patterns，保留i9 source/runner/confirmation/raw不变，不改生产engine/classifier。

## P2 固定结构
fresh context/target/permission gate → 1次application-root AXChildren → root-child prefix owner/role/subrole → 每个eligible rootchild最多1次AXChildren → immediatechild prefix owner/role/subrole → aftercontext/target → exit。
固定两条edge：applicationroot→rootchild→immediatechild terminal，**不是递归walker**。

- rootchildren最多前2个occurrence，原序与omittedcount保留，不假设本次正好2。
- 进程内retain refs，CFEqualroot及previousrefs得到opaque equalitytokens。每次occurrence/edge保留；重复element仅查询一次，不能重复expand。
- unique非root元素只AXUIElementGetPid/AXRole/AXSubrole；精确code/type/availability/timing。GetPid是响应AXowner，不默认等于hosteditem的原creator/app。
- eligible仅owner成功且属于当前MenuBarAgent、role成功且在 **AXMenuBar, AXGroup, AXWindow**。才允许1次该节点AXChildren。allowlist只是探测许可，不证明statusitem。
- 不expand AXApplication/AXMenu/AXMenuItem/button/item/unknownrole/ownerfailed/foreignowner；记录原因，不fallback。
- 两container合计最多16个immediatechild occurrence。unique子节点仅owner/role/subrole；无论role均terminal；self/cycle/repeatededge保留不追踪。
- typededges保留parenttoken/childtoken/relationship/queryID/occurrenceindex，不扁平化explicitRelations。

## 硬限制
1liveprocess（gate拒绝也消耗）；rootAXChildren1；eligiblecontainerAXChildren≤2；rootoccurrences2；childoccurrences总计16；metadataops≤64；AXtimeout100ms；wholeprobe5sec/outer10sec。
每remote read之前budget检查，partial/omit/earlystop原因保留。timeoutsettingfail/malformed/targetchange/budget不得retry/fallback。aftercontext紧随boundedmetadata；changed/incomplete限相关性，matchingendpoints不证明中间无变化。

## P3 实机前测试与报告
Synthetic要走**实际bounded query dispatch**，不只是虚构finalsummary。覆盖duplicate rootoccurrences、self/cycle、owner/rolefail、containereligibility、menuexclude、terminalchildren、oversizedarrays、budget、gatedenial、contextchange。核心：每occurrence accounted；repeat不repeatquery/expand；无thirdrelationship/alternatequery。
只新tests+one gatedprobe:
PYTHONDONTWRITEBYTECODE=1 python3 R/test_immediate_topology.py
PYTHONDONTWRITEBYTECODE=1 python3 R/run-immediate-topology.py --output-prefix immediate-topology-i10
git diff --check
唯一prefix禁止覆写，source/runner/test/config/binaryhash、实际confirmation provenance、命令/逐query结果/beforeaftercontext。live发现defect保留invalid并返回，不变体重跑。
写 immediate-topology.md 分开occurrences/equalityclasses；containerrole与terminalbutton/itemrole；respondingAXowner和未解creator归属；acquired/omitted/failed/intentionallyunqueried。回答该固定depth暴露什么，不宣称persistentidentity/fullinventory/activation/visibility/movement/capture。提1个nextquestion，stopreport不自动classifier/backendintegration。

## 保留
禁止title/description/value/menucontents/identifierharvesting/action/capture/input/assertion/manager/privateload/settingslayout/restart/install/commitpush；禁止AXWindows/AXMenuBar/AXExtrasMenuBar/navigation-orderfallback。
保持旧product/DMG8548358782019f401b0398ee24afdeaf4adcea10f51819d6dbf1558423e591d7；保护scope+priorevidence含增删。无appoldtests/rebuild/package，Finder人工验收另待。
返回 sameChatGPT ITERATION10 EXECUTED，tests/solelive/rawtopologycontext/report/preservation后独立复核。
