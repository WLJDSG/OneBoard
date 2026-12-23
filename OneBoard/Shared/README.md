# Shared · 跨功能系统协调

提供权限、快捷键、菜单入口、浮窗、目录授权和 Finder 请求等跨模块集成。

## 阅读入口

- [MenuBarManager.swift](MenuBar/MenuBarManager.swift)
- [HotkeyManager.swift](Shortcuts/HotkeyManager.swift)

## 归属边界

Core 放基础能力，Shared 放多个功能共同使用的系统协调。只服务单一功能的新代码优先放回对应模块，避免 Shared 成为杂物目录。

[返回工程结构](../README.md)

## 子目录

| 目录 | 职责 |
| --- | --- |
| Shortcuts | 全局快捷键与绑定面板 |
| InteractionRuntime | 滚轮、截图独立运行进程，配置快照与生命周期 |
| Permissions | 权限、目录访问与系统能力状态 |
| FileIntegration | Finder 请求与桌面文件操作 |
| WindowManagement | 统一窗口会话协调器（`WindowSessionCoordinator.swift`）、受保护窗口基类、浮窗与悬停生命周期 |
| MenuBar | 主菜单与启动恢复 |
| UI | 跨模块授权行与排序控件 |
