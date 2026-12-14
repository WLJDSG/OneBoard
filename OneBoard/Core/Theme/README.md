# Core · Theme

集中设置窗口、工具面板和菜单浮窗共用的颜色、字体、动效与组件样式。

- [AcrylicAndScrollSupport.swift](AcrylicAndScrollSupport.swift) — 跨模块共享的亚克力视觉背景视图与横向滚轮平滑滚动物理衰减监听
- [AppAppearance.swift](AppAppearance.swift) — 跟随系统/浅色/深色外观，读取 `appAppearance` 并应用
- [AppearanceReveal.swift](AppearanceReveal.swift) — 用旧外观快照与扩大的透明圆孔过渡主题切换，避免闪色
- [ComponentLibrary.swift](ComponentLibrary.swift) — 主/次按钮、面板、列表行、关闭与置顶按钮样式
- [FeaturePanelDesign.swift](FeaturePanelDesign.swift) — 工具面板色板、动效时长、标题栏、图标按钮与空状态
- [OneBoardColors.swift](OneBoardColors.swift) — 强调色、语义色与自适应文本色令牌
- [OneBoardTheme.swift](OneBoardTheme.swift) — 声明式主题模型 v2（浅/深色色板、背景/壁纸、布局、卡片/按钮、自定义图标）与主色派生引擎
- [OneBoardCSSCompiler.swift](OneBoardCSSCompiler.swift) — OneBoard CSS 样式子集双向解析与序列化编译器（含行级语法诊断）
- [OneBoardThemeManager.swift](OneBoardThemeManager.swift) — 主题加载、实时草稿预览、资产目录与 `.obtheme.zip` 一键导出/导入
- [SettingsDesign.swift](SettingsDesign.swift) — 设置调色板、尺寸、表单、卡片、导航与选择器组件
- [TypographyModifiers.swift](TypographyModifiers.swift) — `OneBoardTextStyle` 与 `oneBoardFont` 字体修饰符

[返回 Core](../README.md) · [工程结构](../../README.md)
