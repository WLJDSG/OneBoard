# App · 应用装配

应用生命周期、全局设置及设置窗口装配。

## 阅读入口

- [WidgetExtensionRecovery.swift](WidgetExtensionRecovery.swift) — 覆盖安装后核对磁盘与运行中扩展的文件标识，仅通知仍加载旧二进制的本应用小组件退出。
- [AppDelegate.swift](AppDelegate.swift)
- [FinderFileVisibility.swift](FinderFileVisibility.swift) — 按选择设置或撤销隐藏标志，不递归处理目录。
- [FinderMenuCut.swift](FinderMenuCut.swift) — 访达剪切的剪贴板版本、文件身份校验和移动操作。
- [FinderMenuSymbols.swift](FinderMenuSymbols.swift) — 自定义访达菜单与预览共用的命令图标。
- [FinderMenuPolicy.swift](FinderMenuPolicy.swift) — 访达四类选区的菜单偏好、命令归类及预览缓存。
- [FinderMenuController.swift](FinderMenuController.swift) — 在访达弹出原菜单前按命中目标构建菜单，处理原命令转发、服务与扩展命令识别。
- [FinderMenuAccessibility.swift](FinderMenuAccessibility.swift) — 限定访达进程的辅助功能菜单与选区读取。
- [FinderMenuEditor.swift](FinderMenuEditor.swift) — 合并按场景编辑的访达命令与跨场景 OneBoard 操作，共用右键菜单预览。
- [FinderServices.swift](FinderServices.swift) — 系统服务分发与访达菜单的单一接管入口，协调独立插件、兼容实现和偏好。
- [PluginsSettingsView.swift](PluginsSettingsView.swift) — 已安装插件、插件市场和开发者工具的管理界面
- [InstalledPluginSearch.swift](InstalledPluginSearch.swift) — 插件搜索匹配、已安装来源筛选与空状态判断
- [OneBoardApp.swift](OneBoardApp.swift)
- [OneBoardToolAccess.swift](OneBoardToolAccess.swift) 连接登录会话、锁屏与本机待办选择器，按当前匿名主体和安装域查询授权候选。
- [SingleInstanceLock.swift](SingleInstanceLock.swift) — 主进程 `flock` 单实例独占锁
- [HistorySettingsView.swift](HistorySettingsView.swift) — 剪贴板和截图与录屏各自的历史设置及插件入口
- [FileSettingsView.swift](FileSettingsView.swift) — 访达右键菜单与文件工具设置
- [ScheduleSettingsView.swift](ScheduleSettingsView.swift) — 日历与待办合并后的统一设置页
- [AppPreferencesView.swift](AppPreferencesView.swift) — 外观、语言与开机自启偏好页，切换语言后提示重启
- [LiveThemeCanvasDockView.swift](LiveThemeCanvasDockView.swift) — 真实窗口 Figma 实时画布右侧可调宽三栏检查器（属性/图层/CSS 覆写）
- [LiveThemeCanvasOverlays.swift](LiveThemeCanvasOverlays.swift) — 全窗口拦截器、快捷键、悬停尺寸标注、圆角直拖、贴纸变换框与顶部悬浮工具条
- [LiveThemeCanvasInspectorControls.swift](LiveThemeCanvasInspectorControls.swift) — 画布撤销/重做历史栈、可键入数值滑块、Hex 颜色行与本机字体选择器
- [LiveThemeCanvasLayersAndShowcase.swift](LiveThemeCanvasLayersAndShowcase.swift) — 自由贴纸图层面板、局部覆写清单、元素树与组件样本墙
- [PluginSchemaSettingsView.swift](PluginSchemaSettingsView.swift) — JS 插件声明式 `settingsPages.fields` 自动渲染设置表单
- [SettingsSearch.swift](SettingsSearch.swift) — 设置搜索关键词、插件页面标识和 AI 中心分段路由
- [SettingsNavigationItem.swift](SettingsNavigationItem.swift) — 设置侧边栏导航项封装
- [OneBoardDatabaseBootstrap.swift](OneBoardDatabaseBootstrap.swift) — 集中注册各业务模块的数据库迁移步骤
- [OneBoardModuleHooksBootstrap.swift](OneBoardModuleHooksBootstrap.swift) — 启动时向独立业务 Target 注入 AI 模型选择器与推理能力
- [OneBoardPluginsBootstrap.swift](OneBoardPluginsBootstrap.swift) — 微内核插件总装配入口，集中注册插件与领域事件订阅

## 归属边界

只负责组装功能模块和启动/退出协调，业务实现留在 Modules。

[返回工程结构](../README.md)
