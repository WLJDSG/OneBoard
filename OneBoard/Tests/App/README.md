# Tests · App

应用装配层回归：设置页语言/占位符渲染、窗口描边与 Alpha 遮罩取景、快速启动迁移与安全输入。

## 文件

- [OneBoardToolAccessTests.swift](OneBoardToolAccessTests.swift) 验证只读选择器只显示当前主体和数据域创建的待办，并限制分页与标题长度。
- [SettingsWindowManagerTests.swift](SettingsWindowManagerTests.swift) — 检查浮窗切换时后台和最小化设置窗口的可见性与应用激活策略。
- [WidgetExtensionRecoveryTests.swift](WidgetExtensionRecoveryTests.swift) — 核对当前进程映射，排除同名程序、其他设备和无效进程。
- [AppLanguageRenderTests.swift](AppLanguageRenderTests.swift) — 设置 ONEBOARD_PREFERENCES_RENDER 后按明暗外观渲染设置页 PNG，未设置则跳过。
- [AppPreferencesAndOutlineTests.swift](AppPreferencesAndOutlineTests.swift) — 中英文案与格式占位符；窗口 Alpha 描边跨屏/透明间隙/圆角；窗口截图缩放与背景复制。
- [InstalledPluginSearchTests.swift](InstalledPluginSearchTests.swift) — 已安装插件字段匹配、来源筛选与空状态恢复。
- [QuickLaunchMigrationTests.swift](QuickLaunchMigrationTests.swift) — 快速启动中英文、首字母匹配和按需读取绑定；槽位迁移保留占用且幂等；安全输入下 Option 键与截图路由；菜单图标高度与含天数的运行时长。
- [SingleInstanceLockTests.swift](SingleInstanceLockTests.swift) — 主进程 `flock` 单实例锁互斥与释放后重入测试。

[返回 Tests](../README.md)
