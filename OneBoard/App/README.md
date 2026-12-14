# App · 应用装配

应用生命周期、全局设置及设置窗口装配。

## 阅读入口

- [AppDelegate.swift](AppDelegate.swift)
- [OneBoardApp.swift](OneBoardApp.swift)
- [SingleInstanceLock.swift](SingleInstanceLock.swift) — 主进程 `flock` 单实例独占锁
- [HistorySettingsView.swift](HistorySettingsView.swift) — 剪贴板与截图/录屏历史的统一保留策略设置页
- [ScheduleSettingsView.swift](ScheduleSettingsView.swift) — 日历与待办合并后的统一设置页
- [AppPreferencesView.swift](AppPreferencesView.swift) — 外观、语言与开机自启偏好页，切换语言后提示重启
- [LiveThemeCanvasDockView.swift](LiveThemeCanvasDockView.swift) — 真实窗口 Figma 实时画布选中外框与右侧停靠属性/CSS 覆写面板
- [PluginSchemaSettingsView.swift](PluginSchemaSettingsView.swift) — JS 插件声明式 `settingsPages.fields` 自动渲染设置表单
- [SettingsNavigationItem.swift](SettingsNavigationItem.swift) — 设置侧边栏导航项封装
- [OneBoardDatabaseBootstrap.swift](OneBoardDatabaseBootstrap.swift) — 集中注册各业务模块的数据库迁移步骤
- [OneBoardModuleHooksBootstrap.swift](OneBoardModuleHooksBootstrap.swift) — 启动时向独立业务 Target 注入 AI 模型选择器与推理能力
- [OneBoardPluginsBootstrap.swift](OneBoardPluginsBootstrap.swift) — 微内核插件总装配入口，集中注册插件与领域事件订阅

## 归属边界

只负责组装功能模块和启动/退出协调，业务实现留在 Modules。

[返回工程结构](../README.md)
