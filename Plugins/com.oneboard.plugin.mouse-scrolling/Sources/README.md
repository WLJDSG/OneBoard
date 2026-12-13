# Sources · 鼠标滚动插件源码

- [MouseScrollingPluginEntry.swift](MouseScrollingPluginEntry.swift)：实现 `OneBoardNativePluginEntryPoint`，注入宿主上下文并导出设置页插槽与 `refresh` 动作。
- [MouseScrollConfiguration.swift](MouseScrollConfiguration.swift)：鼠标滚动参数模型与指数追随缓动曲线。
- [MouseScrollService.swift](MouseScrollService.swift)：基于 `CGEventTap` 与 `CADisplayLink` 的外接鼠标滚轮平滑与反转引擎。
- [MouseScrollSettingsView.swift](MouseScrollSettingsView.swift)：面向宿主设置页插槽的 SwiftUI 配置卡片。
