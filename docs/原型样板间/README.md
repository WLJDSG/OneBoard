# OneBoard 全模块高保真原型样板间（Hi-Fi Prototype）

长期可演进的原生 SwiftUI 高保真原型基座，直接编译仓库真实的 `OneBoard/Core/Theme/`（[SettingsDesign.swift](../../OneBoard/Core/Theme/SettingsDesign.swift)、[FeaturePanelDesign.swift](../../OneBoard/Core/Theme/FeaturePanelDesign.swift)、[ComponentLibrary.swift](../../OneBoard/Core/Theme/ComponentLibrary.swift)、[OneBoardColors.swift](../../OneBoard/Core/Theme/OneBoardColors.swift)、[AcrylicAndScrollSupport.swift](../../OneBoard/Core/Theme/AcrylicAndScrollSupport.swift)），自动读取 `Info.plist` 版本号，与正式应用保持 1:1 的同结构、同尺寸、同文案。

## 改版与上线收口流程

1. **改前先动原型**：修改 UI 或页面布局前，直接在样板间对应页面更新，仅对本次改动区块标记 `.prototypeStatus(.iterating("..."), highlightIterating: state.highlightIteratingOnly)`，渲染效果图或打开交互窗口确认后再落到 `OneBoard/Modules/`。
2. **上线即收敛基线**：修复完成或新功能上线后，**必须将样板间对应模块同步更新并收敛回 `.launched`（已上线基线）**，移除过时的「迭代中 / 规划 / 方案对比」角标与分支，禁止只增不改导致旧状态堆积。

## 运行、校验与批量渲染

```bash
# 仅编译校验（验证原型与真实主题组件 1:1 兼容，支持 mtime 增量跳过）
bash docs/原型样板间/run-preview.sh --check

# 列出全部窗口形态与设置页参数
bash docs/原型样板间/run-preview.sh --list

# 打开可交互原生 macOS 样板间窗口（默认干净的已上线基线，支持深浅色与「高亮迭代中」开关）
bash docs/原型样板间/run-preview.sh

# 一键批量原生离屏渲染全部 12 张核心页面 PNG 到 预览/ 目录
bash docs/原型样板间/run-preview.sh --render-all

# 只渲染单页（例如本地知识库或文件处理窗口）
bash docs/原型样板间/run-preview.sh --surface screenMemory --render /tmp/kb.png
bash docs/原型样板间/run-preview.sh --surface settings --tab intelligence --render /tmp/settings-kb.png
```

编译产物与模块缓存位于 `.build-work/oneboard-prototype/`，不影响已安装 OneBoard 或 `build/OneBoard.dmg`；加 `--rebuild` 可强制全量重编。

`--surface` 可选值：`settings`、`screenMemory`、`textTools`、`launcherAndMenu`、`clipboardAndShelf`、`notchShelf`、`fileProcessing`、`scheduleWidgetsRecording`、`networkAndCapture`。

## 覆盖范围（已上线基线）

| 窗口形态 | 对应的真实实现 | 原型展示内容 |
| --- | --- | --- |
| 设置窗口 | `App/OneBoardApp.swift` + 各设置页 | 真实 4 大分组 17 个设置页（含迭代中「插件：已安装 / 插件市场 / 开发者」、「本地知识库」、「数据与备份」含回想画面/本地模型占用与 iCloud E2EE 个人知识库开关） |
| 回想 · 本地知识库 | `Modules/ScreenMemory/` + `Modules/LocalIntelligence/` | 顶部三标签（回想 / 个人知识库 / 文件与范围）、紧凑记录与隐私清理胶囊、本机问答与单行来源芯片、左列表右详情知识库、本机与 NAS 目录范围 |
| 开发工具箱 | `Modules/TextTools/Views/TextToolsView.swift` | 3 分类手风琴侧栏，覆盖 AI 文本、JWT / JSON / 时间戳 / Diff / 正则 / Cron / UUID·ULID / 脱敏与洗表 / 二维码与扫码 / 本机 IP |
| 菜单栏 / 命令面板 / 启动台 | `Shared/MenuBar/` + `Modules/Launcher/` | 主菜单栏浮窗、命令面板（`sh` 终端速查与 AI 风险解释、`cb`/`tr`/`ask`/`cron`）、全屏启动台 |
| 剪贴板浮窗 | `Modules/Clipboard/Views/TopAcrylicClipboardView.swift` | 780×560 浮窗：筛选、搜索、图片 OCR 条目、变量模板 |
| 刘海暂存区 | `Modules/FileStaging/Views/NotchShelfView.swift` | 640×228 暗色面板：拖入 / 隔空投送、暂存 chip 拖出、「文件处理」入口 |
| 文件处理窗口 | `Modules/FileStaging/Views/FileProcessingWindow.swift` | 620×440 独立窗口：文件横条带勾选、五个动作图标、结果列表可拖出或「保存到…」 |
| 日程 / Mac 状态 / 小组件 / 录屏 | `Modules/Calendar`、`Modules/SystemStatus`、`Modules/ScreenRecording` | 月历待办、Mac 状态与 AirPods 三端电量（左/右/仓）、交互式待办小组件、录屏胶片时间轴裁剪与 GIF 导出、截图标注与翻译窗口 |
| 网络抓包工作台 | `Modules/NetworkCapture/Views/CaptureWorkbenchView.swift` | 抓包总览、独立本地 Mock 服务与任意两次请求 JSON Diff |

## 目录结构

| 路径 | 用途 |
| --- | --- |
| [Sources/](Sources/README.md) | 样板间核心兼容层、模型、外壳、分页面源码与渲染宿主 |
| [预览/](预览/README.md) | 由 `--render-all` 原生离屏渲染的高清 PNG 效果图 |
| [run-preview.sh](run-preview.sh) | 真实主题直编、增量缓存、健康校验与批量渲染脚本 |

[返回文档导航](../README.md)
