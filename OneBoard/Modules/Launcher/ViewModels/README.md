# Launcher · ViewModels
命令面板与全屏启动台的视图状态协调。
## 文件
- [CommandPaletteViewModel.swift](CommandPaletteViewModel.swift) — 命令面板输入防抖、键盘导航与结果执行。
- [LaunchpadMotionState.swift](LaunchpadMotionState.swift) — 启动台高频帧动画状态（进出缩放、翻页偏移、文件夹展开进度），与业务状态隔离。
- [LaunchpadViewModel.swift](LaunchpadViewModel.swift) — 全屏启动台分页、拼音过滤、拖拽排序、文件夹合并与隐藏管理。
