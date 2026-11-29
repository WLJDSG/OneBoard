# C2C iteration8：只读会话上下文
状态 EXECUTING。iteration7 ACCEPTED_FOR_OBSERVED_RESEARCH_SCOPE，outputs13/14与源码原始记录被独立检查，无新阻塞缺陷，整体OPEN。

R=.build-work/macos27-validation/backend-research。
1. 新文件 session-context-probe.m、run-session-context.py、test_session_context.py；保持旧研究文件不变。先核对SDK声明位置；candidate Ice/Utilities/ScreenState.swift只提供非公开lock hint线索，不复制missing=>false默认值。
2. allowlist：CGSessionCopyCurrentDictionary availability成功/null/invalidtype；SDK onconsole/logincomplete独立typed值；sessionuid vs euid只输出matches/differs/unknown（不username/fulldict）；可选CGSSessionScreenIsLocked明确nonpublichint、missing/wrongtype=>unknown；candidate readonly display checks asleep/awake与lock分离，不screen/window/serial；UTC/monotonic/launcher/self identity/currentMenuBarAgentPID+startgeneration。
3. 单一nativecollector只launch一次、单snapshot；5秒outertimeout，固定displaycap和omitted/unavailable。targetbeforeafter变化只限相关性，不重试。不observer/poll/等状态变化/请求用户动作。无AXcalls、无私有frameworkload、unlock/lock/wake/focus/input/permissionprompt/statusitem/restart/assertion/manager/settings/capture。禁止dump额外privatekeys或搜general系统日志。
4. 实机前fixtures：missingdict/keys、invalidtypes、true/falsehint、usermismatch、console/login冲突、display独立于lock、targetchange、timeout、malformed；unknown保持unknown，sleep不等于locked，consolelogin不证明AX可用。唯一session-context-i8prefix，hashsource/runner/test/config/binary、exactcommands/querytimestamps/exit/fieldsource/type。只新research checks+gitdiffcheck。
5. 写session-context.md：potentialcontextblockernow / noblockerobservedinsnapshot / contextunresolved三态，不倒推旧时状态或因果。报告后停止，不自动做AX。下一问题供复核。
6.保护旧research及product/guard/DMG hash8548358782019f401b0398ee24afdeaf4adcea10f51819d6dbf1558423e591d7，含增删。Finder/externalretrieval不在此轮，不appbuild/tests/package/install/commitpush。
7.ITERATION8EXECUTED，test与solelive输出/report/raw/preservation/一个nextquestion返回同一ChatGPT复核。
