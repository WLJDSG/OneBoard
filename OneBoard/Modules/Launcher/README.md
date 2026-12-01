# Launcher · 命令面板与全屏启动台

提供全局居中命令面板（Command Palette）与经典全屏启动台（Launchpad），共用本机应用索引、全链路拼音模糊匹配与使用频次统计。

## 目录结构

- `Models/`：应用条目、启动台分页与文件夹模型、命令面板条目、搜索引擎及使用频次结构。
- `Services/`：本机应用扫描与原生图标缓存、拼音模糊匹配、内联即时工具、各模块命令聚合、SQLite 持久化、四指捏合监听、系统 `⌘Space` 替代监听及统一协调器。
- `ViewModels/`：命令面板与全屏启动台状态协调。
- `Views/`：命令面板、全屏启动台网格、文件夹展开浮层与设置页。
- `WindowManagement/`：居中 `NSPanel` 与鼠标所在屏黑色磨砂全屏 `NSWindow` 生命周期管理。

## 协作边界

- 持久化表 `launcher_layout_state` 与 `launcher_usage_stats` 通过 `DatabaseManager`（`v12_launcher_state`）注册，启动台布局同步镜像到 `PrivateDataRepository`（`application_state`）以随 `CloudSync` 备份与恢复。
- 四指捏合通过动态加载 `MultitouchSupport.framework` 实现，不依赖输入监控权限；替代系统 `⌘Space` 通过辅助功能 `CGEventTap` 实现，关闭开关即立即恢复系统原生快捷键。

[返回模块导航](../README.md) · [工程结构](../../README.md)
