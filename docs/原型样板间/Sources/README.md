# 原型样板间源码

存放直接编译仓库真实主题的 OneBoard 全模块高保真 SwiftUI 原型源码。

| 路径 | 用途 |
| --- | --- |
| [Pages/](Pages/README.md) | 按真实窗口形态拆分的 6 组高保真页面实现，后续新增功能直接在对应页面增量扩展，上线后收敛为已上线基线 |
| [PrototypeCoreShim.swift](PrototypeCoreShim.swift) | 轻量 `OneBoardCore` 兼容层，使仓库 `OneBoard/Core/Theme/` 源码无需改动即可直接编译 |
| [PrototypeModels.swift](PrototypeModels.swift) | 全模块演示状态、`PrototypeFeatureStatus` 生命周期状态模型、16 个设置 Tab 与 15 项工具箱枚举 |
| [PrototypeShellView.swift](PrototypeShellView.swift) | 顶层窗口切换栏、动态已上线基线徽章、深浅色与「高亮迭代中」总控外壳 |
| [PreviewHost.swift](PreviewHost.swift) | 独立 AppKit 窗口入口、`--list` 清单输出与 `--render` 原生离屏 PNG 渲染宿主 |

[返回样板间入口](../README.md)
