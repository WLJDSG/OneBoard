# Tests · 回归测试

按被测目标分目录保存宿主 SwiftPM 回归测试；运行命令为 `swift test`（在 `OneBoard/` 目录执行），测试 target 的 `path` 仍为 `Tests`，子目录自动参与编译。

## 目录

- [Modules/](Modules/README.md) — 各功能模块测试，与 `OneBoard/Modules/` 的模块一一对应。
- [App/](App/README.md) — 应用级偏好、语言渲染与快速启动迁移。
- [Core/](Core/README.md) — 数据库与主题基础。
- [Shared/](Shared/README.md) — 权限、快捷键、共享菜单栏与交互运行时。
- [FinderSync/](FinderSync/README.md) — Finder 扩展的命令与权限契约。
- [CrossModule/](CrossModule/README.md) — 跨模块回归、渲染与历史批次验收。

## 约定

- 新测试放入对应目录并命名 `<被测功能>Tests.swift`，不再平铺到 `Tests/` 根目录，不使用批次、日期或人名做前缀。
- 新增模块时同步创建 `Modules/<模块名>/` 测试目录与 README；跨模块测试才放 `CrossModule/`。
- 真实窗口、权限、鼠标与拖放交互仍需桌面验收，构建或单测通过不能代替。
- 文档或目录调整后运行 `python3 ../../script/check_docs.py`（仓库根目录执行亦可）。

[返回工程结构](../README.md)
