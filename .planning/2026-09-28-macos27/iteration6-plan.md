# C2C 迭代 6：受控根节点采集

状态：EXECUTING 已完成 P1–P3，待独立审阅。保持总体目标与所有已通过应用/包验证，不重复检查。

## 计划
1. 保存当前 v3c source/runner。实现 R/root-acquisition-probe.m、run-root-acquisition.py、test_root_acquisition.py，R=.build-work/macos27-validation/backend-research。单一 binary，两参数 framework-mode=no-explicit-load|explicit-load 与 query-order=children-first|metadata-first。读取 dyld 已加载 image 的实际状态，no-explicit-load 不能叫 framework absent。不得强制 unload。
2. 当前 bundle identity 查找唯一 MenuBarAgent，记录 PID 与可用进程 generation；若变化/不唯一，停止。不得复用存储 PID。无递归树遍历、无身份分类。
3. 固定 A(no-load,children-first)→B(load,children-first)→C(load,metadata-first)→D(no-load,metadata-first)，各新进程同一 binary/launcher。主序列 AXChildren 与 identifier/role/subrole 依指定顺序；然后统一 diagnostic tail：root advertised attribute names、AXWindows、AXExtrasMenuBar。每查询独立事件：序号、耗时、错误码、返回类型、空/非空、集合数量，不覆盖字典。
4. 只看立即返回引用：PID查询结果、role/subrole、与 root 和其它引用的 CF 相等关系。保留每个 occurrence；root-equal 标 self_reference 后不再遍历。不读 title/description/value/menu/action description。
5. 每 AX 请求100ms（记录设置超时失败），每进程5秒/160操作/最多16引用，外层10秒。最多四进程；只有单因子 pair 有对比结果才反序重复该 pair，总计最多六进程。target变化、超时、malformed或探针缺陷一律保留并停止，不在本轮修一版重跑矩阵。
6. 实机前 synthetic harness tests：空数组、unsupported、invalid types、self/repeated refs、预算耗尽、进程变化、timeout/nonzero、精确顺序、无递归/变更调用。唯一输出prefix root-acquisition-i6，禁止覆盖。记录 source/runner/test/binary/config hashes、command、加载image状态、权限/launcher、每进程结果及比较。
7. 写 root-acquisition-comparison.md：reproducible contrast / no reproducible contrast / invalid comparison 三选一，说明时间混杂、框架对照是否实际成立；仅提出下一最小假设。对 product protected scope 校验变更与增删，git diff --check。旧应用测试与DMG不重跑。

## 边界
不启动隐藏assertion、不构造manager/代理/委托、不AX操作/写属性、不输入/截图/权限prompt/状态项创建/应用重启/迁移/安装/提交推送。框架dlopen的内部影响未独立审计。Finder人工验收仍待反馈。

## 返回
c2c_macos27 ITERATION6 EXECUTED，释放真实测试/矩阵输出，等待同一ChatGPT对话独立复核。已接受DMG SHA256仍8548358782019f401b0398ee24afdeaf4adcea10f51819d6dbf1558423e591d7。
