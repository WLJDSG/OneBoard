# Tests · Shared

跨模块共享能力回归：基础交互运行时、文件访问/剪贴板分类、Option 长按、敏感操作授权、系统能力与工作区导航。

## 文件
- [BasicInteractionRuntimeTests.swift](BasicInteractionRuntimeTests.swift) — 配置消息独立成行并保留设置；宿主主线程阻塞时仍响应，EOF 退出。
- [FileAccessPermissionTests.swift](FileAccessPermissionTests.swift) — 其他应用数据目录边界、剪贴板文件分类不依赖文件存在、仅访问拒绝才提供授权。
- [MenuBarStartupRecoveryTests.swift](MenuBarStartupRecoveryTests.swift) — 菜单栏 `trackedApplications` 错误关联记录修复与备份校验。
- [OptionHoldBindingsTests.swift](OptionHoldBindingsTests.swift) — 官方工具与快捷搜索的快捷键覆盖、分组和插件动作检查、普通键短按回放、长按拦截、连续输入顺序、物理键码、输入字符变化、旧绑定兼容、左右修饰键显示、鼠标中键及侧键录入、拖动阈值与事件顺序、短按回放、长按拦截与未绑定按键放行、切换按键重新计时、键盘释放关闭、鼠标释放停留、组合键抑制和面板不抢焦点。
- [SensitiveOperationAuthorizerTests.swift](SensitiveOperationAuthorizerTests.swift) — 生物识别不可用/失败时给出可操作说明并保留系统原因。
- [SystemCapabilityViewModelTests.swift](SystemCapabilityViewModelTests.swift) — 初始化不在主线程探测 Helper、退出不触发权限重启、刷新/取消/禁用辅助功能与录屏、登录启动失败提示、网关 Helper 安装/禁用鉴权。
- [WorkspaceNavigationLayoutTests.swift](WorkspaceNavigationLayoutTests.swift) — 长侧边栏标题选中时保持单行。
- [WorkspaceNavigationTests.swift](WorkspaceNavigationTests.swift) — 日常工具可达、维护分组独立、桌面创建不依赖 Finder 扩展菜单、菜单分组、持久化设置目标有效、菜单栏布局恢复、跨区排序与卡片数量限制。

[返回 Tests](../README.md)
