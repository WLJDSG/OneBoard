# C2C iteration 7：AXMenuBar 单层采集

状态 PLAN_RECEIVED。第 6 轮 ACCEPTED_FOR_OBSERVED_RESEARCH_SCOPE（审阅完整 outputs 11/12、原始数据及代码），无阻塞缺陷，无需重跑；整体 OPEN。

R=.build-work/macos27-validation/backend-research。

1. 保持 iteration6 全部 source/controller/test/binary/config/output 不变。新增 menubar-root-probe.m、run-menubar-root.py、test_menubar_root.py。固定无显式框架加载，记录 entry/exit loaded images，不 dlopen/dlclose。查询当前唯一 MenuBarAgent、PID/kernel start generation、现有 AX trust；不满足先决条件即记录停止。
2. 仅一次新探针进程、持有同一 application root，间隔 0.5 秒进行两次相同直接采集。每次第一个属性请求只为 root AXMenuBar。期望 AX 元素或显式空/错误；array/其他类型视 malformed。记录 exact code/type/timeout setup/sequence/duration。有效 ref 记录 root equality、第二次与第一次 equality，保留两次 occurrence，使用局部 opaque label。仅查返回 ref owner PID/result、role/subrole，保留失败。self_reference / non_self_reference 后终止，不能推断真实状态项或持久身份。
3. 每次采集前后及 exit 检查 target generation。100ms AX timeout、整个探针5sec/32 metadata ops、外层10sec。timeout setup failure/targetchange/malformed/budget停止。unsupported/novalue不重试。禁止 AXChildren/ChildrenInNavigationOrder/Windows/ExtrasMenuBar/parent/actions/geometry/identifier/title/description/menu contents，禁止fallback/递归/classifier/activation/UI。
4. 实机前 synthetic tests：顺序、空/unsupported/wrongtype/selfrefs、跨采样相等/不等、owner/role失败、generation变化、timeout setting/process timeout/incomplete evidence，validator拒绝returnedref关系查询。静态API检查仅辅助。唯一menubar-root-i7 prefix禁止覆写，记录source/runner/test/config/binaryhash、命令/编译/launcher/权限/images/raw/exit。只一次live launch，失败保留不得变体重跑。
5. 写 menubar-root-acquisition.md：distinctref只证明该上下文返回不同引用，selfref无新root，unsupported/empty无ref，invalid/prereq/timeout无采集结论；AXMenuBar role不证明状态项surface，sameprocessequality不证明restartstable，本lookup不解释旧v2差异。一个新问题供审阅，不自动扩展。
6. before/after保护scope含增删，保持DMG 8548358782019f401b0398ee24afdeaf4adcea10f51819d6dbf1558423e591d7。只跑新research checks和git diff --check。不重跑产品/打包，不安装/权限prompt/偏好布局修改/重启/commit/push。Finder待人工，MenuBarHider下载不在此轮。
7. 提交 ITERATION7 EXECUTED 与两份执行记录/raw/report/preservation/一条新假设，同一 ChatGPT 对话复核。
