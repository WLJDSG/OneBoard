# OneBoard 全模块高保真原型样板间（Hi-Fi Prototype）

长期可演进的原生 SwiftUI 高保真原型基座，直接编译仓库真实的 `OneBoard/Core/Theme/`（[SettingsDesign.swift](../../OneBoard/Core/Theme/SettingsDesign.swift)、[FeaturePanelDesign.swift](../../OneBoard/Core/Theme/FeaturePanelDesign.swift)、[ComponentLibrary.swift](../../OneBoard/Core/Theme/ComponentLibrary.swift)、[OneBoardColors.swift](../../OneBoard/Core/Theme/OneBoardColors.swift)、[AcrylicAndScrollSupport.swift](../../OneBoard/Core/Theme/AcrylicAndScrollSupport.swift)），自动读取 `Info.plist` 版本号，与正式应用保持 1:1 的同结构、同尺寸、同文案。

## 改版与上线收口流程

1. 按[设计规范](../产品文档/设计规范.md)在现有样板间增量修改对应页面，不另建一次性预览。样板间直接编译宿主主题文件，试验方案的差异留在原型内。只对本次变更标记 `.iterating` 或 `.planned`，例如 `.prototypeStatus(.iterating("..."), highlightIterating: state.highlightIteratingOnly)`。
2. 直接向用户展示交互预览或渲染图。方向未定时可在同一原型中对比方案。用户确认后再修改宿主或插件的正式界面，已确认的同版方案可直接沿用。
3. 修复或新功能上线后，同步对应原型并恢复 `.launched`，移除本次临时高亮、过时角标与方案开关。

## 运行、校验与批量渲染

```bash
# 仅编译校验（验证原型与真实主题组件 1:1 兼容，支持 mtime 增量跳过）
bash docs/原型样板间/run-preview.sh --check

# 访达合并编辑、模型选择、AI 整理与分组确认（27–32）
bash docs/原型样板间/run-preview.sh --render-menus

# 列出全部窗口形态与设置页参数
bash docs/原型样板间/run-preview.sh --list

# 打开可交互原生 macOS 样板间窗口（默认干净的已上线基线，支持深浅色与「高亮迭代中」开关）
bash docs/原型样板间/run-preview.sh

# 一键批量原生离屏渲染核心页面 PNG 到 预览/ 目录
bash docs/原型样板间/run-preview.sh --render-all

# 只渲染单页（例如本地知识库或文件处理窗口）
bash docs/原型样板间/run-preview.sh --surface screenMemory --render /tmp/kb.png
bash docs/原型样板间/run-preview.sh --surface settings --tab intelligence --render /tmp/settings-kb.png

# 文件处理独立插件与访达右键菜单。可加 --overlay file、folder、archive 或 mixed 切换样例。
bash docs/原型样板间/run-preview.sh --surface fileProcessing

# 桌面小组件，查看账号与周期额度、AirPods 电量。可加 --widget-size small/medium/large、--dark、--split-pods 或 --device-count 1/2/4/5/8。
bash docs/原型样板间/run-preview.sh --surface scheduleWidgetsRecording --overlay widgets

# 预览录屏入口、刘海步数和停止后编辑的流程。点击「模拟一次点击」增加示例步数。
bash docs/原型样板间/run-preview.sh --surface notchShelf --overlay stepGuide
```

编译产物与模块缓存位于 `.build-work/oneboard-prototype/`，不影响已安装 OneBoard 或 `build/OneBoard.dmg`；加 `--rebuild` 可强制全量重编。

`--surface` 可选值：`settings`、`screenMemory`、`textTools`、`launcherAndMenu`、`clipboardAndShelf`、`notchShelf`、`fileProcessing`、`scheduleWidgetsRecording`、`networkAndCapture`、`appUninstaller`、`quickLook`、`remoteDesktop`。

## 远程桌面（规划）

[产品与技术方案](../架构与技术/远程桌面方案.md) · [九张高清图](预览/README.md#远程桌面规划稿)

```bash
# 切换 --overlay phone / landscape / pad / mac / pair / tools / network，或在窗口顶部选择。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay mac

# 直接体验跨网场景。用 --overlay cloudflare 可直接打开授权预览。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay network

# 直接体验已授权的个人自动中继，切换网络和用量状态。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay relay

# 仅更新远控预览，不触及其他模块图片。
bash docs/原型样板间/run-preview.sh --render-remote
```

Mac 窗口内点选缩略图后试方向键和滚轮，点「…」打开放映或暂存。手机和 iPad 可切换指针、演示、输入、暂存。配对页可核对两端状态和模拟授权、接管及直连失败。所有操作都作用于样例。

「跨网连接」中点「连接 Cloudflare → 模拟完成授权」，切到「iCloud 延迟」查看邀请切换，再切到「直连受限」查看换网提示。重置后先选「iCloud 延迟」再授权，切回「同一 Wi-Fi」可完成首次配置同步。

首次授权时可打开「直连失败时自动中继」。已连接的用户也可点「授权中继」。模拟获准查看后，在「直连受限」和「手机 5G」间切换，观察中继与直连的变化。中继时切换到「达到停用线」或「用量未知」，模拟暂停中继。所有数字均为样例，样板间不会登录账户、部署云资源或消耗流量。

## 覆盖范围（已上线基线）

| 窗口形态 | 对应的真实实现 | 原型展示内容 |
| --- | --- | --- |
| 设置窗口 | `App/OneBoardApp.swift` + 各设置页 | 真实 4 大分组 17 个设置页（含迭代中「插件：已安装 / 插件市场 / 开发者」、「本地知识库」、「数据与备份」含回想画面/本地模型占用与 iCloud E2EE 个人知识库开关） |
| 回想 · 本地知识库 | `Modules/ScreenMemory/` + `Modules/LocalIntelligence/` | 顶部三标签（回想 / 个人知识库 / 文件与范围）、紧凑记录与隐私清理胶囊、本机问答与单行来源芯片、左列表右详情知识库、本机与 NAS 目录范围 |
| 开发工具箱 | `Modules/TextTools/Views/TextToolsView.swift` | 3 分类手风琴侧栏，覆盖 AI 文本、JWT / JSON / 时间戳 / Diff / 正则 / Cron / UUID·ULID / 脱敏与洗表 / 二维码与扫码 / 本机 IP |
| 菜单栏 / 命令面板 / 启动台 | `Shared/MenuBar/` + `Plugins/com.oneboard.plugin.launcher/` | 主菜单栏浮窗、命令面板（`sh` 终端速查与 AI 风险解释、`cb`/`tr`/`ask`/`cron`）、启动台网格、列表、分区搜索和 AI 排版 |
| 应用管理 | `Plugins/com.oneboard.plugin.app-uninstaller/` | 应用筛选、容量分布、关联文件、隐私授权和废纸篓监听 |
| 剪贴板浮窗 | `Modules/Clipboard/Views/TopAcrylicClipboardView.swift` | 780×560 浮窗：筛选、搜索、图片 OCR 条目、变量模板 |
| 刘海暂存区 | `Plugins/com.oneboard.plugin.file-staging/Sources/NotchShelfView.swift`、`Plugins/com.oneboard.plugin.screenshot/Sources/StepGuideStatusPanel.swift` | 文件暂存与隔空投送、录屏入口、操作指南步数及停止编辑 |
| 文件处理窗口 | [独立文件处理插件](../../Plugins/com.oneboard.plugin.file-processing/Sources/FileProcessingWindow.swift) | 620×440 窗口与访达右键菜单联动。点「＋」添加视频样例，勾选文件夹、压缩包或混选，切换文件暂存联动。所有操作使用模拟数据。 |
| 日程 / Mac 状态 / 小组件 / 录屏 | `Modules/Calendar`、`Modules/SystemStatus`、`Modules/ScreenRecording` | 月历待办、Mac 状态与 AirPods 三端电量（左/右/仓）、交互式待办小组件、录屏胶片时间轴裁剪与 GIF 导出、截图标注与翻译窗口 |
| 网络抓包工作台 | `Modules/NetworkCapture/Views/CaptureWorkbenchView.swift` | 抓包总览、独立本地 Mock 服务与任意两次请求 JSON Diff |

## 目录结构

| 路径 | 用途 |
| --- | --- |
| [Sources/](Sources/README.md) | 样板间核心兼容层、模型、外壳、分页面源码与渲染宿主 |
| [预览/](预览/README.md) | 由 `--render-all` 原生离屏渲染的高清 PNG 效果图 |
| [run-preview.sh](run-preview.sh) | 真实主题直编、增量缓存、健康校验与批量渲染脚本 |

[返回文档导航](../README.md)
