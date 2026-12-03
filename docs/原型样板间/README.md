# OneBoard 全模块高保真原型样板间（Hi-Fi Prototype）

长期可演进的原生 SwiftUI 高保真原型基座，直接编译仓库真实的 [SettingsDesign.swift](../../OneBoard/Core/Theme/SettingsDesign.swift) 与 [FeaturePanelDesign.swift](../../OneBoard/Core/Theme/FeaturePanelDesign.swift)，与正式应用保持 1:1 的同结构、同尺寸、同文案。

改版流程：先在样板间对应页面改原型并渲染效果图确认，再落到 `OneBoard/Modules/`。原型与实现不一致时以原型为设计基准、以实现为行为基准，两边同步修改。

## 运行与批量渲染

```bash
# 打开可交互原生 macOS 样板间窗口（支持深浅色切换、「高亮本次新增」开关与全页面真实交互）
bash docs/原型样板间/run-preview.sh

# 一键批量原生离屏渲染全部核心页面 PNG 到 预览/ 目录
bash docs/原型样板间/run-preview.sh --render-all

# 只渲染单页
bash docs/原型样板间/run-preview.sh --surface fileProcessing --render /tmp/out.png
```

编译产物与模块缓存位于 `.build-work/oneboard-prototype/`，不影响已安装 OneBoard 或 `build/OneBoard.dmg`。

`--surface` 可选值：`settings`、`textTools`、`launcherAndMenu`、`clipboardAndShelf`、`notchShelf`、`fileProcessing`、`scheduleWidgetsRecording`、`networkAndCapture`。

## 覆盖范围

| 窗口形态 | 对应的真实实现 | 原型展示内容 |
| --- | --- | --- |
| 设置窗口 | `App/OneBoardApp.swift` + `App/HistorySettingsView.swift` | 真实侧栏分组与全部设置页；「数据与备份」为本机占用 + iCloud 备份合并页 |
| 开发工具箱 | `Modules/TextTools/Views/TextToolsView.swift` | 侧栏 3 个分类 + 页内胶囊切换工具，JWT / JSON / 时间戳 / UUID·ULID / Diff / 正则 / Cron / 二维码 |
| 菜单栏 / 命令面板 / 启动台 | `Shared/MenuBar/` + 启动器 | 主菜单栏浮窗、命令面板（`sh` 终端速查与 AI 风险解释）、全屏启动台 |
| 剪贴板浮窗 | `Modules/Clipboard/Views/TopAcrylicClipboardView.swift` | 780×560 浮窗：筛选、搜索、图片 OCR 条目、变量模板 |
| 刘海暂存区 | `Modules/FileStaging/Views/NotchShelfView.swift` | 640×228 暗色面板：拖入 / 隔空投送、暂存 chip 拖出、「文件处理」入口 |
| 文件处理窗口 | `Modules/FileStaging/Views/FileProcessingWindow.swift` | 620×440 独立窗口：文件横条带勾选、五个动作图标、结果列表可拖出或「保存到…」 |
| 日程 / Mac 状态 / 小组件 / 录屏 | `Modules/Calendar`、`Modules/ScreenRecording` | 月历待办、4 设备电量、桌面小组件、录屏胶片时间轴裁剪与 GIF 导出 |
| 抓包工作台 | `Modules/NetworkCapture/Views/CaptureWorkbenchView.swift` | 空态同构：header 状态胶囊、186pt 工作区侧栏、会话条、三步骤引导、footer |

v1.1 规划功能（独立本地 Mock 服务、请求 Diff）在抓包子页面中用顶部「本地 Mock（v1.1）／请求 Diff（v1.1）」切换查看，不属于当前版本实现。

## 目录结构

| 路径 | 用途 |
| --- | --- |
| [Sources/](Sources/README.md) | 样板间模型、外壳、分页面源码与渲染宿主 |
| [预览/](预览/README.md) | 由 `--render-all` 原生离屏渲染的高清 PNG 效果图 |
| [run-preview.sh](run-preview.sh) | 编译、交互运行与批量渲染脚本 |

[返回文档导航](../README.md)
