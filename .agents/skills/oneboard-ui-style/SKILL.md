---
name: oneboard-ui-style
description: 设计、实现、调整或审查 OneBoard 原型、macOS 宿主及官方插件的界面样式。适用于页面布局、间距、主题与配色、排版、图标、控件、滚动视图、交互反馈和动效。纯业务逻辑、滚轮算法或单纯翻译无需触发。
---

# OneBoard 界面样式规范

## 执行流程

1. 对照[设计规范](../../../docs/产品文档/设计规范.md)和同模块已上线页面，定位真实调用方。涉及窗口、焦点、拖拽或输入时查[交互约束](../../../docs/工程约束/视觉与快捷键.md)。只做审查时，报告具体页面、可观察问题和可复用组件，不修改原型或产品。
2. 改界面时执行[原型确认与上线流程](../../../docs/原型样板间/README.md#改版与上线收口流程)，预览命令见[运行说明](../../../docs/原型样板间/README.md#运行校验与批量渲染)。按下表选择实现，局部需求优先调整调用处，修改公共组件前查清其他调用页面。
3. 按[设计检查](../../../docs/产品文档/设计规范.md#设计检查)验收并说明未验证项。文案检查、测试和交付按[项目约定](../../../AGENTS.md#检索与验证)执行。复现或验收滚动、卡顿和窗口交互缺陷时使用 [oneboard-live-regression](../oneboard-live-regression/SKILL.md)。

## 组件选择

优先复用 [Core/Theme](../../../OneBoard/Core/Theme/README.md) 和 [Shared/UI](../../../OneBoard/Shared/UI/README.md)。设计或替换图标、组件和动效时查[组件与图标参考](../../../docs/架构与技术/UI图标与组件库.md)，没有合适资源再自行实现。

| 界面 | 实现入口 |
| --- | --- |
| 设置、编辑与授权 | `SettingsPalette`、`SettingsBackdrop`、`SettingsForm`、`SettingsCard`、`SettingsActionStyle` |
| 侧栏与选择 | `WorkspaceNavigationItem`、`SettingsDropdownPicker`、`SettingsSegmentedPicker` |
| 账号、权限、排序 | `AccountSettingsPageTemplate`、`AuthorizationRow`、`SettingsReorderList` |
| 工具面板 | `FeaturePalette`、`FeaturePanelHeader`、`FeaturePanelIconButton`、`FeatureSelectionStyle`、`FeatureEmptyState` |
| 通用操作 | `OneBoardPrimaryButtonStyle`、`OneBoardSecondaryButtonStyle`、`OneBoardCloseButton`、`OneBoardPinButton` |
| 独立官方插件 | [插件 SDK](../../../Plugins/_SDK/OneBoardPluginSDK.swift) 的 `PluginPalette`、`PluginSettingsCard`、`PluginActionStyle`、`PluginFieldStyle` |
| 外观管理与切换 | [AppAppearance](../../../OneBoard/Core/Theme/AppAppearance.swift)、[AppearanceReveal](../../../OneBoard/Core/Theme/AppearanceReveal.swift) |

独立插件先核对 SDK 实际可见的接口和主题刷新路径，避免直接依赖宿主内部类型。
