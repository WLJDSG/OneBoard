# 抓包工具页面原型源码

可运行的 SwiftUI 页面原型源码，用于确认抓包工作台的布局与交互；不含真实抓包、代理或模型调用，编译运行见[页面说明](../README.md)。

| 文件 | 用途 |
| --- | --- |
| [CaptureWorkbenchView.swift](CaptureWorkbenchView.swift) | 三栏工作台、请求列表与详情、AI 面板、发送预览、重放、规则、设置及历史会话弹窗 |
| [CaptureDesignModel.swift](CaptureDesignModel.swift) | 页面设计用数据契约与示例请求，含勾选、焦点和演示状态 |
| [CaptureInteractionDesign.swift](CaptureInteractionDesign.swift) | 列表、筛选与结果反馈的动效及时长常量，复用 OneBoard 主题动效 |
| [PreviewHost.swift](PreviewHost.swift) | 独立 AppKit 窗口、主菜单及主题最小编译桩，迁入 OneBoardKit 时不要复制 |

[返回文档导航](../../../README.md)
