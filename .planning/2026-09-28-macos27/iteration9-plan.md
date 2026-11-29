# C2C iteration9：带同时会话上下文的单次AXChildren读取
状态 EXECUTING（仅准备与测试；用户解锁桌面确认待回复，零live launches）。iteration8 ACCEPTED_FOR_OBSERVED_RESEARCH_SCOPE（outputs15/16及source/sdk/raw/protection），整体OPEN。

R=.build-work/macos27-validation/backend-research。
1. 新 contextual-acquisition-probe.m、run-contextual-acquisition.py、test_contextual_acquisition.py；旧证据不变。user确认是实际消息，不是CLIack。记录消息reference/timestamp。已发送一次“确认已解锁并停留桌面”请求，未回复，勿重复问。用户需保持普通用户desktop，不人为lock/switch/sleep；不请求credentials/screenshots/logs/改autolock。无确认先完成全部准备，返回prepared blocked on user confirmation，zero launch，不poll/schedule。
2. 固定顺序：actualconfirmation→target唯一/成功generation+AXtrust无prompt→beforecontext→gate→最多一次root AXChildren→立即aftercontext+target→report。同一个process，不分离collector；不要求target等于historical，只要求本次stable，historydifference另记。
3. publicsessiontypedcomplete/onconsole必须true、sessionusermatches、完整displaycap8证据且有awake；缺失/无效/不一致/omitted不采集。nonpubliclockhinttypedtrue禁止读取并记录与用户确认冲突；typedfalse允许；hintmissing/wrongtype在public条件满足+用户确认时允许且明确unknown，不默认false。AXpermission/target未知不采集。描述性collector disposition不能代替gate。
4. root AXChildren一次前设置100msAXtimeout并记录；错误/type/arraycount/timing。最多16refs仅type和CFEqualroot本地比较，不读返回ref任意属性。多余omit。aftercontext必须紧随read，blocking/materialchange/unavailable/targetchange→context correlation inconclusive，raw保留。matchingbracket不证明期间无转换。
5. probe整体5sec，outer10sec，最多1liveprocess（gate拒绝也消耗），无second/sleep/retry/fallback/repairrelaunch。无AXMenuBar/其他关系、递归/classifier/action/assertion/manager/input/capture/privateload/unlockwake/permissions/restart/layoutdata/install/commitpush。
6. 实机前synthetic：无确认zero launches、gate拒绝zero reads、hintunknown/false/true、publicfailure、permission/targetfail、恰好1read、afterchange、invalidtype/oversizedarray/timeoutpartial。验证无returnedrefquery/fallback/classifier；static仅辅助。唯一contextual-acquisition-i9prefix、source/runner/test/config/binaryhash、实际确认来源、命令/launcher/target/timestamps。
7. contextual-acquisition.md准确notattempted / attemptedunderdocumentedcontext / correlationinconclusive；非空不证明backend，错误相同不排除sessioneffect，和历史不同不是锁屏因果对照。oldproducttestsclosed/Finder独立。保护oldresearch/product/DMG8548358782019f401b0398ee24afdeaf4adcea10f51819d6dbf1558423e591d7含增删+gitdiffcheck，不rebuild/package。
