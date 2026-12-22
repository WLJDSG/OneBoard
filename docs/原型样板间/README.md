# OneBoard 全模块高保真原型样板间（Hi-Fi Prototype）

长期可演进的原生 SwiftUI 高保真原型基座，直接编译仓库真实的 `OneBoard/Core/Theme/`（[SettingsDesign.swift](../../OneBoard/Core/Theme/SettingsDesign.swift)、[FeaturePanelDesign.swift](../../OneBoard/Core/Theme/FeaturePanelDesign.swift)、[ComponentLibrary.swift](../../OneBoard/Core/Theme/ComponentLibrary.swift)、[OneBoardColors.swift](../../OneBoard/Core/Theme/OneBoardColors.swift)、[AcrylicAndScrollSupport.swift](../../OneBoard/Core/Theme/AcrylicAndScrollSupport.swift)），自动读取 `Info.plist` 版本号，与正式应用保持 1:1 的同结构、同尺寸、同文案。

## 改版与上线收口流程

1. 按[设计规范](../产品文档/设计规范.md)在现有样板间增量修改对应页面，不另建一次性预览。样板间直接编译宿主主题文件，试验方案的差异留在原型内。只对本次变更标记 `.iterating` 或 `.planned`，例如 `.prototypeStatus(.iterating("..."), highlightIterating: state.highlightIteratingOnly)`。
2. 直接向用户展示交互预览或渲染图。方向未定时可在同一原型中对比方案。用户确认后再修改宿主或插件的正式界面，已确认的同版方案可直接沿用。
3. 修复或新功能上线后，同步对应原型并恢复 `.launched`，移除本次临时高亮、过时角标与方案开关。

## 设置中心与快捷面板（迭代中）

双击 [打开设置与菜单栏原型.command](打开设置与菜单栏原型.command) 或使用下列命令切换到新版布局。普通启动仍使用现有基线。

```bash
bash docs/原型样板间/run-preview.sh --workspace
bash docs/原型样板间/run-preview.sh --workspace --tab menuLayout
bash docs/原型样板间/run-preview.sh --workspace --tab files --trash --dark
bash docs/原型样板间/run-preview.sh --render-workspace
```

- 设置侧栏可搜索、折叠、整理。左下角的月亮切换样板间外观，在「菜单栏」页右侧查看实时预览。
- 「菜单栏」的三个区域支持跨区拖动，眼睛切换显示，省略号提供移动选项。搜索包含已隐藏工具。
- 「文件与访达」分为右键菜单和文件工具。五种场景可直接点选，选择废纸篓后在预览区切换空白处或项目。已隐藏操作在列表底部展开。
- 本方案默认模拟已安装官方插件。卸载后可从侧栏搜索并前往市场，重新安装的工具进入更多工具。预览状态保留在本次会话中。
- 使用 `--workspace --tab files --file-tools` 查看文件工具。渲染图见 [46–51](预览/README.md)。

## AI 工具访问（已上线）

以下为已验收的历史演示，保留原布局和短码场景。正式版已取消短码，当前流程见[使用指南](../产品文档/使用指南.md#ai-工具访问)。

双击 [打开AI工具访问原型.command](打开AI工具访问原型.command) 进入「授权 → AI 工具访问」。默认关闭。页脚是演示操作区，场景和最近五条活动只在样板间内存中保留。原型不访问真实待办、系统权限、客户端或 MCP 服务。

1. 打开总开关，点「模拟配对」。对照 OneBoard 与模拟客户端的短码，选择「两端一致，继续」。配对和授权共用 90 秒。按 Esc、拒绝或离开页面可取消。
2. 勾选「读取待办」「新建待办」，选定一条本地待办和有效期，点「授权并连接」。本次连接断开时许可失效，选「15 分钟」会额外限制时长。
3. 点「模拟调用」预览一项写入，试用「允许一次」或「拒绝」。60 秒未确认时取消。用「管理权限」调整工具和范围。
4. 再点「模拟配对」连接未验证客户端。它只能在本次连接中使用 JSON 格式化。分别试用单个客户端的「撤销」、「断开全部」和总开关。撤销时该客户端待确认的请求立即失效。
5. 从「演示场景」试用配对码不一致、未授权工具、缺少系统权限或超时。系统提醒事项同步仅用于说明缺少系统权限的情形。用「重新演示」清空样例。

可直接打开 [配对](预览/53-本机配对.png)、[工具与期限](预览/54-选择工具与期限.png)、[连接管理](预览/55-管理客户端.png)、[逐次确认](预览/56-确认写入-深色.png)和[撤销结果](预览/57-已撤销.png)。

```bash
bash docs/原型样板间/run-preview.sh --workspace --access grant
bash docs/原型样板间/run-preview.sh --workspace --access confirm --dark
bash docs/原型样板间/run-preview.sh --check-access
bash docs/原型样板间/run-preview.sh --render-access
```

`--access` 可选 `off`、`waiting`、`pair`、`mismatch`、`grant`、`unknown`、`connected`、`confirm`、`denied`、`system` 和 `revoked`。客户端管理的四款示例可在样板间内模拟配置与还原。正式应用通过「授权 → AI 工具访问」操作本机服务，保留默认系统权限页。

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

# 文件处理独立插件与访达右键菜单。可加 --overlay file、folder、archive 或 mixed 切换样例。--overlay space 可对照压缩包、文件夹和文档预览。
bash docs/原型样板间/run-preview.sh --surface fileProcessing

# 桌面小组件，查看账号与周期额度、AirPods 电量。可加 --widget-size small/medium/large、--dark、--split-pods 或 --device-count 1/2/4/5/8。
bash docs/原型样板间/run-preview.sh --surface scheduleWidgetsRecording --overlay widgets

# 预览录屏入口、刘海步数和停止后编辑的流程。点击「模拟一次点击」增加示例步数。
bash docs/原型样板间/run-preview.sh --surface notchShelf --overlay stepGuide
```

编译产物与模块缓存位于 `.build-work/oneboard-prototype/`，不影响已安装 OneBoard 或 `build/OneBoard.dmg`；加 `--rebuild` 可强制全量重编。

`--surface` 可选值：`settings`、`screenMemory`、`textTools`、`launcherAndMenu`、`clipboardAndShelf`、`notchShelf`、`fileProcessing`、`scheduleWidgetsRecording`、`networkAndCapture`、`appUninstaller`、`quickLook`、`remoteDesktop`。

## 远程桌面（Mac 设备首页与其他场景示例）

[产品与技术方案](../架构与技术/远程桌面方案.md) · [远程桌面预览](预览/README.md#远程桌面规划稿)

```bash
# 体验新版 Mac 设备首页，或直接查看有问题的自检页。单独导出 35–45 号图。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay desk-home
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay desk-issues --dark
bash docs/原型样板间/run-preview.sh --render-remote-devices

# 切换 --overlay phone / landscape / pad / mac / pair / tools / network，或在窗口顶部选择。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay mac

# 对照查看移动端操作设置中的两档画质。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay quality

# 从配对首页开始，或直接查看开启、授权、首帧结果和重连。加 --ipad 可切换为平板。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair-open
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair-confirm
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair-save
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair-saved

# 直接体验跨网场景。用 --overlay cloudflare 可直接打开授权预览。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay network

# 直接体验已授权的个人自动中继，切换网络和用量状态。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay relay

# 单独查看已记住设备的外出模式。加 --render 和输出路径可单独导出这一张。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair --remembered

# 查看出门前自检示例，切换网络并模拟锁屏后的重连。
bash docs/原型样板间/run-preview.sh --surface remoteDesktop --overlay pair --preflight

# 仅更新远控预览，不触及其他模块图片。
bash docs/原型样板间/run-preview.sh --render-remote
```

「设备」按已在本机安装的 Mac 远控插件第二版界面展示。此处基线只对应窗口设计，远控插件尚未公开发布。样板间与正式窗口共用[设备图标](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Desktop/RemoteDeviceArt.swift)和[山湖画面](../../Plugins/com.oneboard.plugin.remote-desktop/Engine/Desktop/RemoteLandscape.swift)。点「添加设备」查看短时配对邀请或附近设备。点击样例二维码模拟连接请求，选择本次连接或保存并信任，完成模拟选屏后才开始共享。取消选屏不保存新权限。点手机或平板管理权限，点齿轮进入设置。

可信设备平时通过身份验证即可连接。首页「外出模式」用于选定设备的限时待机，可选择接电时防止闲置睡眠。检测按设备区分同网画面记录、跨网连接与锁屏恢复。样例不会访问真实设备或修改系统设置。下方「配对与授权」保留此前的双端流程演示，外出模式以新版「设备」页为准。

手机和 iPad 的操作页可直接点按画面中的缩略图，长按约 0.35 秒后拖动，双指捏合或张开缩放，放大后滑动平移视野。触控板同时可用，滑动会从当前指针位置继续移动，轻点即可单击。手机底栏可切换触控板、键盘和速启面板，速启面板按 Mac 键盘排列图标，最右边的快捷搜索会聚焦 Mac 的搜索窗口。

手机点击顶部画质档位，Mac 窗口和全屏时点「…」打开「更多操作」，均可切换画质。默认 1080p（最高 1920 × 1080），可选 720p（最高 1280 × 720）。传输画面按原比例缩小，小于上限的画面不放大。原型仅模拟选项与上限提示，不进行视频编码。

Mac 窗口沿用本机鼠标、触控板和键盘，点选缩略图后可试方向键和滚轮，点「…」打开放映或暂存。配对页可核对两端状态和模拟授权、接管及直连失败。所有操作都作用于样例。

「配对与授权」页在 Mac 点「开启远程」，手机或 iPad 点「扫码连接」，也可输入左侧 6 位一次性配对码后点「连接」。两条路径直接定位这台 Mac。点「关闭」后重开会换码。`--overlay pair-code` 展示已填好配对码的状态。

首次连接在 Mac 核对设备和权限范围。「仅本次连接」默认可查看，断开后不保存设备。「保存并信任」允许该设备今后通过本机认证直接观看和操作受支持的前台文稿，直到撤销。两种选择都要完成首次系统选屏（`--overlay pair-screen`），取消选屏不保存信任。文件传输单独授权。

共享成功后，受信任设备自动保存这台 Mac。首帧下方提示结果，「完成」仅收起提示。`--overlay pair-once` 展示仅本次连接，`--overlay pair-denied` 展示系统拒绝辅助功能后仅可查看。`--overlay pair-verified` 展示本机认证后的可信重连，`--overlay pair-legacy` 展示仍需 Mac 确认的旧设备。扫码、选屏、认证及能力检查均为模拟，二维码仅含样例文字，记录只在当前场景内保留。

Mac 分别显示无人值守、文稿操作、跨网直连、按需唤醒和锁屏系统认证状态。示例中跨网未验证，直连失败即停止，未接入付费中继。按需唤醒及锁屏远程认证不可用。点「出门前自检」查看同网与异网测试，点「管理授权」可调整权限、期限和外出模式。旧设备需在 Mac 上另行授权才可免确认连接。

旧版「配对与授权」场景中，点「外出模式」可设置 1、8 或 24 小时的限时授权。接电防止闲置睡眠和独立应用登录后恢复待命均需另行勾选。点「开启外出模式」，在手机上验证并连接，依次点「模拟断网」「模拟网络恢复」「重新验证并连接」。系统允许时网络恢复后可重试，每次重连都要验证。面容 ID 验证的是 iPhone 上的身份，无法解锁 Mac。外出模式不影响自动锁屏。样板间不会修改本机电源、登录或锁屏状态。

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
| 剪贴板浮窗 | `Modules/Clipboard/Views/TopAcrylicClipboardView.swift` | 780×560 浮窗：筛选、搜索、图片 OCR 条目 |
| 刘海暂存区 | `Plugins/com.oneboard.plugin.file-staging/Sources/NotchShelfView.swift`、`Plugins/com.oneboard.plugin.screenshot/Sources/StepGuideStatusPanel.swift` | 文件暂存与隔空投送、录屏入口、操作指南步数及停止编辑 |
| 文件处理窗口 | [独立文件处理插件](../../Plugins/com.oneboard.plugin.file-processing/Sources/FileProcessingWindow.swift) | 620×440 窗口与访达右键菜单联动。点「＋」添加视频样例，勾选文件夹、压缩包或混选，切换文件暂存联动。所有操作使用模拟数据。 |
| 日程 / Mac 状态 / 小组件 / 录屏 | `Modules/Calendar`、`Modules/SystemStatus`、`Modules/ScreenRecording` | 月历待办、Mac 状态与 AirPods 三端电量（左/右/仓）、交互式待办小组件、录屏胶片时间轴裁剪与 GIF 导出、截图标注与翻译窗口 |
| 网络抓包工作台 | `Modules/NetworkCapture/Views/CaptureWorkbenchView.swift` | 抓包总览、独立本地 Mock 服务与任意两次请求 JSON Diff |

## 目录结构

| 路径 | 用途 |
| --- | --- |
| [Sources/](Sources/README.md) | 样板间核心兼容层、模型、外壳、分页面源码与渲染宿主 |
| [预览/](预览/README.md) | 由 `--render-all` 原生离屏渲染的高清 PNG 效果图 |
| [打开设置与菜单栏原型.command](打开设置与菜单栏原型.command) | 启动新版设置中心与快捷面板的交互预览 |
| [run-preview.sh](run-preview.sh) | 真实主题直编、增量缓存、健康校验与批量渲染脚本 |

[返回文档导航](../README.md)
