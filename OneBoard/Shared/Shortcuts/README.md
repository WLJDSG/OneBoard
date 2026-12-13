# Shared · Shortcuts

注册全局快捷键并提供快速启动绑定设置。

[HotkeyManager.swift](HotkeyManager.swift) 声明剪贴板、截图、翻译、文件架、网关与待办等 `KeyboardShortcuts.Name`，统一注册一次；[QuickLaunchModifierPreset.swift](QuickLaunchModifierPreset.swift) 定义速启全局触发修饰键预设（`⌥` / `⌃⌥` / `⌥⇧` / `⌘⌥`）与 Carbon 掩码映射；[SecureInputMonitor.swift](SecureInputMonitor.swift) 零权限检测 macOS 安全输入锁定状态与来源应用；[SelectedTextReader.swift](SelectedTextReader.swift) 统一通过辅助功能与 `⌘C` 兜底读取前台应用选中文本；[QuickLaunchBindings.swift](QuickLaunchBindings.swift) 维护快速启动键位数据模型与主进程/独立截图进程双端全局热键注册；[QuickLaunchSettingsView.swift](QuickLaunchSettingsView.swift) 与 [QuickLaunchBindingSheet.swift](QuickLaunchBindingSheet.swift) 设置 F1–F12、数字与字母键对应用/文件/文件夹的快速启动，并展示安全输入状态条与修饰键选择器；[OptionHoldBindingsPanel.swift](OptionHoldBindingsPanel.swift) 在仅按住当前速启修饰键满 1 秒后显示键位提示，不安装输入监控。

快捷键只在 `registerAll()` 注册一次，避免旧键位重复触发。

[返回 Shared](../README.md) · [工程结构](../../README.md)
