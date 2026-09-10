# 设计规范入口

通用视觉、设置布局、主题和快捷键规则统一维护在[视觉与快捷键](../工程约束/视觉与快捷键.md)，本页不再复制参数及历史视觉修订。

## 实现入口

| 组件 | 负责内容 |
| --- | --- |
| [SettingsDesign.swift](../../OneBoard/Core/Theme/SettingsDesign.swift) | 设置布局和公共控件样式 |
| [FeaturePanelDesign.swift](../../OneBoard/Core/Theme/FeaturePanelDesign.swift) | 功能面板公共样式 |
| [AppAppearance.swift](../../OneBoard/Core/Theme/AppAppearance.swift) | 应用外观管理 |
| [AppearanceReveal.swift](../../OneBoard/Core/Theme/AppearanceReveal.swift) | 外观切换揭示动画 |

## 设计检查

- 同时检查浅色、深色、长文案、空状态和错误状态。
- 核对真实控件命中、键盘焦点、鼠标离开和系统减少动态效果。
- 共用组件优先；截图冻结原图、标注颜色和刘海外壳保留各自语义。
- 面板尺寸、延时、按钮命中范围及业务交互以相应[专题约束](../工程约束/README.md)为准。

视觉草图保存在 `docs/ui-mockups/`，只作方案参考；真实安装体验的证据写入[开发日志](../开发日志/README.md)。
