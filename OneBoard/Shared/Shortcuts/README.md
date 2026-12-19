# Shared · Shortcuts

注册全局快捷键并提供快速启动绑定设置。

[HotkeyManager.swift](HotkeyManager.swift) 声明剪贴板、截图、翻译、文件架、网关与待办等 `KeyboardShortcuts.Name`，统一注册一次；[QuickLaunchModifierPreset.swift](QuickLaunchModifierPreset.swift) 定义速启全局触发修饰键预设（`⌥` / `⌃⌥` / `⌥⇧` / `⌘⌥`）与 Carbon 掩码映射；[SecureInputMonitor.swift](SecureInputMonitor.swift) 零权限检测 macOS 安全输入锁定状态与来源应用；[SelectedTextReader.swift](SelectedTextReader.swift) 统一通过辅助功能与 `⌘C` 兜底读取前台应用选中文本；[QuickLaunchBindings.swift](QuickLaunchBindings.swift) 维护快速启动键位数据模型与主进程/独立截图进程双端全局热键注册；[QuickLaunchSettingsView.swift](QuickLaunchSettingsView.swift) 与 [QuickLaunchBindingSheet.swift](QuickLaunchBindingSheet.swift) 设置 F1–F12、数字与字母键对应用/文件/文件夹的快速启动，并展示安全输入状态条与修饰键选择器；[QuickLaunchSearch.swift](QuickLaunchSearch.swift) 为绑定面板合并常规与系统应用目录，准备名称和拼音首字母，并按输入筛选候选项；[PhysicalHoldKey.swift](PhysicalHoldKey.swift) 按 macOS 物理键码录入并显示键名，Esc 用于取消，供正式应用与样板间共用；[HoldKeyTap.swift](HoldKeyTap.swift) 仅暂存已绑定的普通键、中键或侧键事件，短按还原一次，长按拦截原操作，计时期间鼠标移出 5 pt 范围则恢复拖动；[OptionHoldBindingsPanel.swift](OptionHoldBindingsPanel.swift) 按住录入的键盘单键、鼠标中键或侧键 1 秒显示绑定窗口，键盘松开关闭、鼠标松开停留，左键执行、右键管理绑定，默认 Option，独立于速启修饰键。

快捷键只在 `registerAll()` 注册一次，避免旧键位重复触发。

[返回 Shared](../README.md) · [工程结构](../../README.md)
