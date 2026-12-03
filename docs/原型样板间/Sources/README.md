# 原型样板间源码

存放直接编译仓库真实主题的 OneBoard 全模块高保真 SwiftUI 原型源码。

| 路径 | 用途 |
| --- | --- |
| [Pages/](Pages/README.md) | 按真实窗口形态拆分的 5 组高保真页面实现，后续新增功能直接在对应页面增量扩展 |
| [PrototypeModels.swift](PrototypeModels.swift) | 全模块演示状态、15 个设置 Tab 映射、14 项工具箱枚举与「高亮本次新增」修饰器 |
| [PrototypeShellView.swift](PrototypeShellView.swift) | 顶层窗口切换栏、深浅色切换与「高亮本次新增」总控外壳 |
| [PreviewHost.swift](PreviewHost.swift) | 独立 AppKit 窗口入口与 `--render` 原生离屏 PNG 渲染宿主（不迁入正式 OneBoardKit） |

[返回样板间入口](../README.md)
