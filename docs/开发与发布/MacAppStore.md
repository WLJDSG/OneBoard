# OneBoard 完整版 Mac App Store 开发计划

目标为个人开发者发行完整 OneBoard，同一主线、共享源码、独立构建和发布。每阶段以证据验收，后续阶段可提前做隔离实验，不据此关闭前置阶段。

|阶段|验收条件|状态|
|---|---|---|
|M0 盘点|逐模块记录证据、规则、替代路径和测试，核清许可与数据流|进行中|
|M1 构建|共用源码，独立签名沙盒包，更新、提权和外部执行入口不可达|arm64 实验包，正式签名待验|
|M2 模块|全部官方模块可离线按需启停，外部代码拒载|16/16 已装包并通过 dyld 预检，离线启停待验，远控另计|
|M3 数据|隔离容器、授权恢复、扩展互通、可回退迁移|已隔离部分入口，迁移待验|
|M4 能力|授权及拒绝两路真机验证，明确等价范围|见第三轮，跨应用与系统授权待实测|
|M5 回归|双渠道功能、资源、隐私和回滚验收|双渠道开发检查通过，发布阻断|
|M6 交付|归档校验、TestFlight 和审核材料齐备|已写草稿，未归档|

本地准备截止于上传之前。账号、标识注册、外发和发布另行授权。

## 跨阶段交付

遵循[双渠道永久开发规范](../../AGENTS.md#双渠道永久开发规范)。M0 登记统一清单，M1/M2 落地本地与 CI 检查入口，M3/M4 登记受限能力和替代测试，M5 验证遗漏、越界与构建反例，M6 核对完整检查报告。工作树待授权集成回 main。

## M0 基线和判据

隔离工作树 HEAD 2b70c47，与开工时 main 一致。逐份读取 Plugins/com.oneboard.plugin.*/manifest.json，基线 16 个 nativeBundle。原工作区只读核对为 17 个，新增 remote-desktop 0.1.0、OneBoardMobile、CoreRust/crates/oneboard-remote、script/build_environment.sh 未跟踪，Cargo 清单和锁、build_app_bundle.sh、package_app.sh、release_plugins.sh 有差异。待其提交后重新核对协议版本、引擎签名、Bonjour、共享内核和移动端断线回收。当前构建不含该增量。

- [审核指南](https://developer.apple.com/app-store/review/guidelines/) 2.4.5 要求沙盒、自包含、用户同意启动、禁止提权和独立升级。2.5.2 限制下载改变功能的代码。4.7 允许特定软件分发模式，涉及原生接口许可、逐次同意、索引和年龄限制，不能据此直接复用动态原生商店。优先随包签名、开关控制生命周期，Finder 等系统集成使用相应扩展点。
- 4.2.7 针对特定软件或服务镜像的客户端，需与通用桌面及被控主机分开评估。5.4 对 VPN 服务要求组织开发者与 NEVPNManager。按[个人开发者](https://developer.apple.com/programs/enroll/)规划，若演变为 VPN 服务则当前身份不满足，普通请求诊断需按真实流量路径单独判断。
- [沙盒配置](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox)、[用户数据保护](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox)、[Apple DTS 对辅助功能的答复](https://developer.apple.com/forums/thread/794253)。AX 跨应用控制无受支持的沙盒实现。屏幕采集、发送事件、注册普通快捷键为不同测试项，不能以一项授权推断其它能力。

### 插件逐项记录

首列为 Plugins/com.oneboard.plugin. 后缀及版本。证据相对该目录，均核对 manifest.json 与源码或构建脚本。下列结论为静态评估，最后一列均待真机验收。“高”表示当前路径依赖受限能力或触及敏感数据，“中”表示有公开接口但需验证授权，“低”表示可优先试装。

|模块|功能、数据与证据|风险和拟保留路径|验收动作|
|---|---|---|---|
|ai-hub 1.0.9|账号、模型请求、代理，Sources/AIHubPluginEntry.swift、ProxyRuntime/Cargo.toml|高，不能任意改其它客户端配置，选定文件导入，代理独立签名按需启动|用假令牌切换，拒绝写入，退出端口关闭|
|app-uninstaller 1.0.3|应用与残留路径，Sources/AppUninstallerPluginEntry.swift|高，全盘枚举与提权清除受限，只扫描获授权目录，系统展示其余位置|模拟目录越界链接不跟随，预览不删除|
|calendar 1.0.7|日程、位置天气，Sources/CalendarPluginEntry.swift、weather-cargo.sh|中，EventKit、联网和定位分别授权，天气沿用 Rust|拒绝定位仍可查看本地月历，撤权后停止读取|
|clipboard 1.0.4|历史、图片与 OCR，Sources/ClipboardPluginEntry.swift|高，明确启用后记录，自动粘贴与手动复制分验|停用后无采集，敏感样本排除，复制可手动粘贴|
|file-processing 1.0.1|压缩、转换，build.sh、CoreRust 的 oneboard-files|高，7zz 可执行依赖与目录越界，优先共享库或签名继承沙盒进程|授权目录往返，恶意归档路径拒绝|
|file-staging 1.0.5|拖放、局域网发送，Sources/FileStagingPluginEntry.swift|中，安全作用域书签及显式接收|移动文件重授权，拒收无落盘|
|gateway 1.0.3|切换系统路由，Sources/OneBoardGatewayHelper.swift|高，现有 sudoers、sudo、安装到 /usr/local 路径不可用，评估只读网络状态和系统设置引导|无提权提示，无系统写入，记录切换差距|
|launcher 1.0.18|应用和文件搜索、标签页，Sources/LauncherPluginEntry.swift|高，NSWorkspace 启动和授权索引分离，跨应用自动化另验|普通快捷键启动，拒绝目录后无结果|
|local-intelligence 1.1.12|屏幕记忆、索引、模型，Package.swift、Sources|高，ScreenCaptureKit 明示采集，限定目录，模型只作数据，按需卸载|拒录零帧，停止后释放，离线检索合成数据|
|mouse-scrolling 1.0.3|全局滚动，Sources/MouseScrollingPluginEntry.swift|高，拦截改写受限，先验应用内 NSEvent，再独立验证系统范围|滚轮和触控板分测，撤权后无拦截|
|network-capture 1.0.5|请求和证书，build.sh、Sources/NetworkCapturePluginEntry.swift|高，自有 URLSession 诊断先验，系统代理、MITM、证书信任独立审查|本地合成请求脱敏，停用无监听或信任变更|
|screenshot 1.0.16|截屏、标注、长图，Sources/ScreenshotPluginEntry.swift|高，ScreenCaptureKit 选屏和手动滚动拼接，自动滚动另验|取消无输出，授权后选区标注导出及拼接|
|system-status 1.0.3|电量、设备与通知，Sources/SystemStatusPluginEntry.swift|中，公开系统指标和显式配对，核查私有 API|离线展示本机，拒绝网络不发现设备|
|text-tools 1.0.5|文本与密码工具，CryptoBridge、build.sh|中，随包静态库，手动输入替代 AX 取词|离线固定样本往返，日志无原文|
|theme-studio 1.0.1|主题编辑，Sources/ThemeStudioPluginEntry.swift|低，随包模块，导入限数据|离线开关、重启保持、拒绝外部代码|
|todo 1.0.2|任务和提醒，Sources/TodoListViewModel.swift|中，选中文本改显式传入，EventKit 单独授权|拒绝提醒仍能本地增改，跨应用不读 AX|
|remote-desktop 0.1.0（仅主目录）|Engine/Mac/RemoteMacCapture.swift、RemoteMacInput.swift、RemoteMacTarget.swift|高，按显示器同意查看，AX 定位不可沿用，CGEvent 另验，文件单独确认|两设备合成文稿分测查看、键鼠、撤权、断连释放，拒绝时无输入|

### 宿主、扩展与供应链

|对象与证据|风险与替代|验收与当前结论|
|---|---|---|
|App_minimal/main.swift、App/AppDelegate.swift、Shared/InteractionRuntime|状态项、单实例锁、交互子进程。中，沙盒容器锁和随包同一可执行文件，登录项改 SMAppService|冷启、用户主动开启登录、退出子进程归零待测|
|Modules/Updates、Core/Plugins、script/package_app.sh、release_github.sh、release_plugins.sh|高，独立升级和外部安装仅官网使用。商店阻止 DMG、开发链接、外部 Helper 和下载，保留注册表|拒载测试见下，仍需确认所有用户入口状态、离线切换与撤销|
|Resources/OneBoard.entitlements、OneBoard.local.entitlements、script/build_app_bundle.sh|高，官网权限与登录 Helper 不直接继承，临时标识申请沙盒、用户选择读写、应用书签、出站网络、日历、定位与音频输入|核对签名实际权限，正式 profile 和应用组待确定|
|FinderSync、App/FinderMenuController.swift|高，现有扩展有家目录临时例外，AX 菜单不可沿用。用 Finder Sync 授权范围和系统服务|仅在选定目录出现，撤权后无操作，待新组签名|
|FolderPreviewExtension、script/build_folder_preview.sh|高，Mach 临时例外要逐项解释，优先只读预览输入|离线预览越界拒绝，未装包|
|Widgets、Shared/Widgets/WidgetSharedSnapshot.swift|中，电量、额度、日程走独立组最小快照|未装包，待测双安装不串读和锁屏隐私|
|Core/Database、Shared/Permissions/FolderAccessStore.swift、Modules/CloudSync|高，ApplicationSecretStore 走 PrivateDataRepository 和遗留偏好，不能假定都在钥匙串。沿用安全作用域书签，实验版隔离组、数据库、停用官网 CloudKit|用临时套件测路径。待测书签过期、拒绝、钥匙串服务命名、选定导出、事务失败回退，禁止直接复用原库或导入令牌|
|Core/NativeBridge、CoreRust/crates、engines、各插件 build.sh|高，限制 FFI 到签名包 Frameworks。天气、文件、抓包、索引和代理逐个核对架构、动态链接及退出|装配范围见第二轮，待逐个核对 Mach-O、Cargo.lock 及传递许可|
|LICENSE、OneBoard/Package.resolved、Plugins 下 Vendor 与 Package.swift|高，根为 GPLv3，需确认贡献者授权及[许可条款](https://www.gnu.org/licenses/gpl-3.0.en.html)与[商店协议](https://developer.apple.com/help/app-store-connect/manage-app-information/provide-a-custom-license-agreement/)兼容性。GRDB 6.29.3、KeyboardShortcuts 2.4.0、LaunchAtLogin 4.2.0 核对 MIT 文本，LunarSwift MIT|宿主附许可。7-Zip 的 LGPL 与 unRAR 限制、OpenSSL 3.6.3、可选 mitmproxy、MLX、Transformers、模型权重与 Rust 逐依赖通知和再分发权待验|
|Resources/PrivacyInfo.xcprivacy、各 manifest 权限和实际调用|高，当前宿主只列磁盘空间原因，不能据此填写不收集。按本地、局域网、云端、第三方 API 区分，逐项核对用途、保存周期、删除及许可|需汇总 UserDefaults、时间戳等实际 API、SDK 报告和隐私标签，检查录制指示和停止后释放|

## M1–M5 可复验步骤

在仓库根目录运行。开发包使用本机架构、macOS 15 起、临时标识 invalid.oneboard.storeprobe 与 ad hoc 签名，位于 .build-work/mas/probe.*/OneBoardStoreProbe.app。未注册标识，不安装，不启动。禁止把该包当成商店归档。官网版仍用原 Package.swift 和发布脚本。

|入口|检查范围|
|---|---|
|`python3 script/check_channels.py`|核对 [清单](../../script/channels.json) 与源码模块目录、注册 ID、渠道适配文件、官方插件清单及版本、依赖、权限、装配和上表。pending 表示上表记录了限制，商店尚未集成。新增功能若只改已有方法且未改变注册、权限和模块边界，仍须人工判断并补测试|
|`python3 -B script/test_check_channels.py`|在内存移除插件、宿主目录、注册 ID、适配文件和依赖，篡改权限、入口和装配状态，确认报错|
|`bash script/build_store_probe.sh`|使用共享 SwiftPM 宿主和 ONEBOARD_MAC_APP_STORE。只把 embedded 模块直接嵌入 Contents/PlugIns，清单位于各自 Contents/Resources，逐个签名再签宿主，核验实际权限。禁止打包下载目录、外部登录助手、开发链接|
|`python3 script/check_channels.py --build`|同一 HEAD 与工作文件内容摘要，串行商店实验包和官网 SwiftPM Debug 构建、两端插件合成场景、共享测试、官网进程和更新回归。缓存分别放在 .build-work/mas/host 与 website。遇到其它构建默认报未验，追加 `--wait 420` 可按步骤等候空闲|
|`python3 script/check_channels.py --full`|执行上述构建与测试，并执行发布阻断。目前没有正式签名、资源与真机验收证据接口，固定以非零退出。不得把静态通过等同发布通过|

隔离回归使用 UUID 偏好套件和合成路径。未运行应用，不验收真实用户交互、授权和资源消耗。在当前账户空闲时按相同样本记录冷启动、空闲 5 分钟 CPU 和常驻内存、开关模块后进程与端口、连续截图峰值、停用后回收。官网另验既有签名、DMG、插件市场、升级和回退。商店逐项验收上表及菜单可见性，当前保留共享 UI，有些已阻断的动作仍可能显示。

## M6 本地预审资料

候选名称 OneBoard，分类候选效率。简介草稿“从菜单栏打开常用工具，在插件中心选择需要的模块。”正式描述、截图、关键词及无障碍说明按上表实测通过项填写。版本基线 1.0.28（29），上架构建号需核对后台。待提供个人开发者账户状态、卖方显示信息、唯一 ID、隐私政策与支持网址。不得用临时标识注册。

1. 本地归档前逐个检查宿主、插件、扩展与按需进程的架构、最低系统、库路径、资源、嵌套签名、沙盒和描述文件。拒绝开发例外、外部下载运行时和未声明权限。完成许可证审查、隐私报告与[加密出口合规判断](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)，不可按工具名称预填豁免。
2. [TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) 测试说明草稿“在干净账户首次启动，从菜单栏进入插件中心，断网启停主题工作室并重启。检查导入时取消文件选择、撤回授权、退出后资源释放。报告系统版本、芯片和复现步骤，隐去文件名和个人内容。”待补授权范围、联系信息、测试构建及崩溃处理流程。
3. 审核演示脚本草稿“打开菜单栏设置，进入插件中心，演示离线启停。使用附带样本文档展示文件授权和取消。涉及屏幕共享时在同一局域网使用第二台测试设备，分步批准查看和操作，再终止会话。”第二设备演示仅在远控实际入包后启用，需补配对方法、演示数据和视频。列明各后台进程用途、启动条件和退出方式。
4. [提交前](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app/) 确认应用隐私、年龄分级、版权、地区、价格、审核联系人、必要测试账号及审核备注。外部上传、邀请、提交和发布均未执行。回退预案为保留官网既有发布链，商店停止后续分发并准备修复构建，避免用低版本覆写新数据库。

## 首轮实验进度及待集成项

- M1 新增 [本地实验构建](../../script/build_store_probe.sh)。编译开关覆盖更新调度、DMG 安装、插件市场下载、Helper、宿主及 SDK 进程执行、TCC 数据库探测、控制中心修复和卸载。仅保留预定包内原生模块的加载路径。普通官网构建不传开关。未核实所有 UI 入口和网络触发路径。
- M2 已试装主题工作室、剪贴板和待办。剪贴板与待办在新偏好套件默认关闭，预设包和快照跳过剪贴板启用。跨应用粘贴保留写入剪贴板，外部应用由用户粘贴。待办取词失败走已有手工添加。主题导入导出的 ditto 归档路径被阻断，JSON 与编辑器待测。未把其它 13 个模块视为永久下架。
- M3 插件 SQLite 路径由 Plugins/_SDK/OneBoardPluginSQLite.swift 生成，在商店沙盒容器内仍使用 OneBoard/oneboard.db 相对路径，宿主使用 OneBoardStore；待测宿主和插件数据协作。屏幕记忆的 ScreenMemoryFileVault.swift 使用 SecItem，后续需按渠道隔离服务与访问组。未复制官网库、书签或钥匙串。
- M4 只读核对主目录 RemoteMacCapture.swift 使用 SCContentSharingPicker 和 SCStream，RemoteMacInput.swift 同时要求 AXIsProcessTrusted 和 CGPreflightPostEventAccess，再通过 postToPid 投递输入。现实现不可直接承诺沙盒被控，先验证选屏只读会话，再在明确授权的测试设备上单独验证事件和目标约束。无法安全限定目标时停止投递。未改主目录，未进行设备测试。
- M5 [隐私标签](https://developer.apple.com/app-store/app-privacy-details/)与[必要理由 API](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)复核。PasteboardMonitor.start/stop 控制轮询，ClipboardRepository 写 SQLite，待确认隐私标记排除与保留期。TodoReminderService 与 AppleRemindersSyncService 分离通知和系统同步。三模块源码初筛未见直接 URLSession 上传，不能推断 SDK 和宿主完全无外发。宿主 UserDefaults、systemUptime 等需逐用途核实补充。
- M6 等待身份、签名与沙盒真机结论，未生成可上传归档。独立工作树未提交，main 尚未包含本规范、检查入口和实现。集成时同时处理 remote-desktop、移动端和构建脚本增量，再运行完整检查。

### 首轮可复核结果

执行 `python3 script/check_channels.py --full --wait 420`，基线 2b70c47，源码摘要 f0444e6ac121711205e0aeae9605aabdd203741d31679e83f0174abe8b48ba8f。日志在本工作树 .build-work/mas/check.log，实验包在 .build-work/mas/probe.x6lPiFwe/OneBoardStoreProbe.app。后续构建使用新目录，以当次输出路径为准。

|检查|结果|
|---|---|
|静态清单、反例|16 个插件、25 个宿主功能 ID，11 个内存反例均成功检出。未把远控未提交文件加入隔离基线|
|商店开发构建|arm64 Debug 成功，ad hoc 深度严格签名和三项实际权限一致。Clipboard、Todo、ThemeStudio 嵌入清单一致，未导入检查所列 AXUIElement、CGEventPost、NSTask 符号。未实际加载或操作|
|商店定向测试|4 项通过，覆盖存储、进程、插件来源与默认禁用、外部原生及脚本加载拒绝、Helper、网关与 TCC 查询阻断。测试进程未模拟真实沙盒授权|
|官网回归|SwiftPM Debug 成功。3 项渠道测试、3 项 ProcessRunner、2 项更新协调器测试通过。对照 Git，Package.swift、Package.resolved、Resources 及官网构建、DMG 和两个发布脚本无改动。未打包、安装或测试线上更新|
|发布门禁|退出 1，仍有 13 个插件待装配，缺发行签名、双端真机验收和资源基准。未制作正式归档，未上传|
|工程检查|git diff --check、脚本语法、本地化通过。check_docs.py 报一处基线断链，Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/README.md 引用的 Cargo.lock 不在 HEAD 且被 *.lock 忽略。需从可信版本恢复该锁，未从主目录复制|

## 第二轮 M1–M5 插件适配

隔离基线的另外 13 项均已完成单模块编译实验。共享各插件 build.sh 的源码入口，商店显式使用 --store-probe，官网仍走原默认路径。以 [统一清单](../../script/channels.json) 生成包内模块和首次启用列表。新偏好默认关闭，逐项启用后保存，阻止预设静默开启敏感能力。按原始清单复核权限，实验包去除 AX、系统管理、自动化、完全磁盘访问、网关 Helper 和局域网声明。清单过滤本身无法隔离进程内代码，需同时检查实现、签名和运行行为。

|模块|商店路径及边界|下一项独立验收|
|---|---|---|
|screenshot|ScreenshotCaptureService 按显示器匹配 [SCScreenshotManager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager)，沿用标注、长截图和录屏。停用跨应用取词、键显和步骤引导|拒绝录屏、拔屏、混合倍率、长图滚动、结束释放|
|全局快捷键|QuickLaunchBindings 过滤非法和重复截图键，保留普通组合键注册，不抢占 Spotlight|冲突、前后台、注销与重新绑定，核对插件停用后无响应|
|mouse-scrolling|MouseScrollService 用本地 NSEvent 和 CADisplayLink 驱动原动画，限定本窗口普通垂直滚轮。跳过触控板精细事件和修饰键组合，跨应用拦截待解|正反向、边界、切窗、停止后释放和触控板透传|
|local-intelligence|保留 MLX、Vision 和屏幕记忆。去除 AX 输入监听和网页地址读取，窗口标题可见性依赖授权。ScreenMemoryFileVault 使用隔离密钥，取钥失败拒写，不回退明文。文件索引仅显式自选目录，停用外部服务|屏幕记忆显式启用、敏感窗口切换、锁钥、拒绝与撤权、停止后无新增记录、书签重启恢复|
|launcher|保留应用启动与普通键绑定，禁用私有触控手势、Dock 干预和模拟粘贴|可见应用、重复键及用户手动粘贴|
|app-uninstaller|保留沙盒可见应用与残留预览，跳过符号链接，阻断监视、卸载、清理、TCC 重置和提权|隔离样本验证越界链接、预览范围与零删除|
|gateway|以 SCDynamicStore、getifaddrs 读网络状态，关闭特权安装和切换|离线、多网卡、路由变化，核对系统配置无写入|
|network-capture|保留 HAR 导入、解析和导出，不安装证书、不启代理守护或 MITM|合成 HAR 往返、敏感头、退出无代理残留|
|ai-hub|保留共享模型界面与直接请求路径，排除代理服务、外部命令和 AX|模拟服务、手工配置、拒绝凭证、取消请求|
|calendar|保留 LunarSwift、天气依赖、系统日历和定位入口|分别拒绝定位、日历、网络，验证手动位置与离线展示|
|file-processing|保留图像和媒体路径，使用源码构建 WebP，排除 7zz 与文件引擎，依赖引擎的归档和改名受限|合成文件转换，越界输出、取消及错误提示|
|file-staging|保留暂存和剪贴板交互，阻断外部命令，未开放入站网络|拖放、重启访问、租约恢复和局域网入口核对|
|system-status|保留公共系统状态路径，禁用私有设备库、外部命令探测与终止进程|电池、无设备、权限不足和刷新停止|
|text-tools|静态链接固定版本 OpenSSL，禁止从环境和工作目录加载动态内核，复用已有回退|部署目标与许可、标准样本和缺少可选内核时的错误路径|

### 远控集成边界

再次只读核对，原窗口 remote-desktop、OneBoardMobile 和 CoreRust/crates/oneboard-remote 仍未跟踪。隔离构建不读取其源码。集成先核对共享协议版本、WebRTC.framework 嵌套签名、邀请资源、单独助手及其配置，再用包内签名组件验证会话生命周期。先验系统选择器授权、撤销及断线停流。输入再独立验焦点、显示器范围、敏感字段、目标退出、抬键与断线释放。RemoteMacTarget.accepts 和 permits 依赖 AX，不能简单去掉 AX 检查来启用 postToPid。[Apple DTS 关于焦点与安全输入的答复](https://developer.apple.com/forums/thread/848711) 说明系统安全输入状态不能证明具体目标可编辑或已接受输入。产品要求保留被控键鼠，不接受只读交付。移动端链路未验。

### 第二轮增补检查与隐私

- `python3 script/tests/remote_preflight.py <远控插件目录>` 仅检查清单、Mac 选屏、目标、输入源码和打包脚本文字，不执行插件或读取 profile。原窗口 0.1.0 静态检查返回非零，识别 WebRTC.framework、WorkerInvitation、独立 OneBoardRemote.app 和 CloudKit。当前脚本未见商店开关与沙盒声明，需查真实签名。此项和隔离工作树双渠道验证分开计数。
- [合成样本](../../script/tests/channel_plugin_scenarios.swift) 随 --build 和 --full 串行编译。模拟三屏异步完成、中屏失败、空屏、反向滚动和 30/60/120 Hz 累计距离，并比较钥匙串服务名称。不会访问真实钥匙串、注入事件或采集屏幕。
- ScreenRecordingEngine 的麦克风默认关闭。商店包加入 [Audio Input](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input) 和 [麦克风用途说明](https://developer.apple.com/documentation/bundleresources/information-property-list/nsmicrophoneusagedescription)，开启录音才请求，拒绝后停止本次录制。录制前复核原显示器，禁止拔屏后转录其他屏幕。官网原始 Info.plist 未见麦克风用途说明，仍需核对最终打包结果。日历天气使用城市坐标，CalendarWeather 通过网络获取天气及 GeoNames 数据，另验用户授权、缓存和外部服务披露。
- 屏幕记忆图片加密不等于元数据加密。ScreenMemoryStore 的标题、OCR 和检索字段需另查 SQLite 落盘和保留期限；多屏背景敏感窗口遮挡效果未验。文件暂存的 LanDropServer 使用 NWListener，实验包无入站权限，当前不能承诺互传。进一步验证监听范围、会话过期及授权目录后再决定入站权限。
- 已纠正 ProxyRuntime 自述的失效目录和构建命令，明确缺锁时须恢复可信版本。文档校验通过不代表官网 AI 代理可以从干净基线构建，本轮未生成或替换依赖锁。

### 第二轮最终验证记录

本轮曾因并发窗口抢占、场景测试 SDK 选择和批量编译缺目标文件失败。补充等待、对齐截图 SDK，取消场景批量编译后整体重跑。验证时还观察到其它会话在个别编译步骤中途启动，本入口按步骤检测和等待，无法替其他会话加锁。未操作其它窗口进程。

运行 `python3 -Bu script/check_channels.py --full --wait 1200`。HEAD 2b70c47，工作内容摘要 184af1b15967a810e407b88a0b0a2b4cc06f04c2652ff1eeeb91d81f91c628b4。记录位于本工作树 .build-work/mas/final.log，产物 .build-work/mas/probe.Wx0bW7Qy/OneBoardStoreProbe.app。上轮三模块数据只保留作历史。

|范围|结果与边界|
|---|---|
|实验装配|16 个模块全部入包，宿主与 16 个入口的 Mach-O 最低版本均为 15.0。arm64 Debug 占盘约 250 MiB（du -sh），不代表发行大小或运行内存|
|签名及依赖|ad hoc 深度严格校验，七项 entitlement 与清单一致。逐个核对权限、资源清单、入口、动态依赖、受限导入与 dlopen_preflight。检查到 MLX Metal 资源。OpenSSL 3.6.3 源码哈希校验通过。未运行插件生命周期，未验证发行签名下动态库加载|
|宿主和插件场景|商店与官网 Debug 各自构建和插件合成场景通过。商店 6 项、官网 5 项 Swift Testing 通过，另有官网 5 项进程与更新 XCTest 通过。官网原始 Resources、Package.swift、Package.resolved、宿主打包和发版脚本无差异|
|发布检查|--full 返回 1，缺少正式签名、双渠道真机权限回归与资源基准。编译仍有并发隔离与弃用警告。未验证官网完整插件发行链、DMG、插件中心交互、升级、设备配对、Apple 审核或双安装回滚|

后续集成先核对远控可复现版本，再用当前账户的隔离测试副本和受控设备验证。若无法安全限制被控目标，阻断完整远控发行并记录实测依据。正式标识、CloudKit 和 App Groups 需与现有官网及移动端规划一并确认。本工作树没有修改主工作区，未提交或合并。

补测官网插件默认构建。未传 --store-probe，使用默认 -O、隔离输出目录 .build-work/mas/website-plugins.2qWVgX6H 和本地 ad hoc 签名。MouseScrolling 与 Screenshot 均编译、严格验签通过，nm 仍检出官网 AX 和事件钩子路径，商店同名模块未见这些导入。不代表真机控制和权限弹窗通过。静态清单反例 13 个均检出，另测包内权限过滤。文档、本地化、构建脚本语法及 git diff --check 通过。

## 第三轮 M3–M5 滚动、快捷键与屏幕记忆

远控必须保留被控键鼠。原工作区提交前不引入其未跟踪源码，也不把选屏测试当作远控交付。基线仍为 2b70c47，第三轮范围仅含隔离树的 16 项。

### 全局滚动

[MouseScrollService](../../Plugins/com.oneboard.plugin.mouse-scrolling/Sources/MouseScrollService.swift) 复用官网离散滚轮判定和方向反转。商店实验分支仅在插件启用、用户开启反转、官网版未运行且系统事件发送预检允许时尝试 [CGEventTapCreate](https://developer.apple.com/documentation/coregraphics/cgevent/tapcreate%28tap%3Aplace%3Aoptions%3Aeventsofinterest%3Acallback%3Auserinfo%3A%29)。该预检是保守前置条件，不能证明过滤能力。系统可清除未授权事件掩码，返回空值时只保留窗口内调整。未请求额外输入监控权限。此处是待真机验证的实验路径，与官网进程架构的差异不作为正式豁免。

- 仅允许 MouseScrolling 导入创建过滤器的符号，掩码限定滚轮。对原始事件原位反向，不模拟投递。触控板、动量、阶段、修饰键、第三轴及已有标记事件直接放行。插件停用、过滤器超时或官网启动后移除全局过滤。窗口内动画在点击或指针离开目标时取消。
- 当前不具备跨应用平滑尾帧。必须实测沙盒预检、过滤器创建、外部应用实际滚动方向与授权撤销四项。没有安全目标验证前禁止向未知窗口补发尾帧。
- 在当前账户空闲且官网未运行时，使用独立文档和浏览器分别实测外接鼠标、触控板和组合缩放。再启动官网核对商店退回应用内，检查重复启停、主线程繁忙、切窗、停用和退出。正常使用时不得接管鼠标。

### 快捷键

- [QuickLaunchBindings](../../OneBoard/Shared/Shortcuts/QuickLaunchBindings.swift) 统一判断插件开关与被占用的 Space；截图键去重并过滤未知键。Carbon 处理器未安装时不注册，旧注册 ID 已注销时丢弃排队回调。
- 商店 [BasicInteractionHost](../../OneBoard/Shared/InteractionRuntime/BasicInteractionRuntime.swift) 经 KeyboardShortcuts 直接调用包内截图的 startAreaCapture，禁用子进程入口及启动。官网保持原交接模式。加入现有 QuickLaunchModifierAndSecureInputTests，覆盖四类修饰键、改绑保留、快照兼容、本地事件和安全输入提示。
- 当前账户空闲时依次验证后台触发、重复按键、插件停用和恢复、与系统快捷键冲突、拒绝录屏授权以及只弹出一套遮罩。取得真实注册回调和截图前不确认全局可用。

### 屏幕记忆

[窗口策略](../../Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryWindowPolicy.swift) 集中自身应用、黑名单、安全输入、隐私浏览标题判断。商店限定 ScreenCaptureKit 包含窗口列表，核对进程、应用标识、窗口号和标题。缩略探测和正式帧在异步采集前后复核，暂停和停用时释放缓存。仅成功写入并保存记录后更新商店去重状态。官网仍使用原显示器范围。

- 窗口标题缺失、窗口切换或无法唯一匹配时可能漏记。安全输入和标题检测无法识别所有敏感内容。过滤器只含获准窗口，不能据此承诺所有系统版本都正确遮挡背景。
- 隔离样本使用两个同标题文档，后台放置带唯一标记的排除窗口。覆盖多显示器、拖窗、暂停、撤权、锁钥、停止后无新记录，抽查画面、OCR、检索索引及待处理队列是否包含标记。不得使用真实用户画面。

### 宿主和二进制边界

复查旧实验包发现，仅拦截设置入口仍会把 Finder AX、模拟复制、更新用 Process 链进宿主。第三轮改为条件编译排除 Finder 菜单接管代码、跨应用取词和按键投递、更新安装脚本与截图子进程启动。商店取词只读当前活动 OneBoard 窗口内的非安全编辑器选区。启动台不编入 Spotlight 和触控板拦截回调。Finder 原生扩展仍待独立签名。官网仍编译这些原有实现。

[检查入口](../../script/check_channels.py) 对实际 Mach-O 分别核对 AX、投递、NSTask 和过滤器符号。对鼠标滚动模块单独检查清单及掩码。符号检查只能发现指定的静态导入。4 个直接构造 Finder AX 菜单的测试在商店构建明确标为不适用，官网保留。官网另外运行 3 个安装器测试；商店不编译替换应用的脚本测试。未以跳过项目抵扣真机验收。

### 第三轮验证记录

`python3 -Bu script/check_channels.py --full --wait 1200`，工作内容摘要 502251856fae18471681ae91a3293cbcde2bf86bc589d00ea2cd77c2e32f45c9，日志 .build-work/mas/third-final.log，实验包 .build-work/mas/probe.LKB2EvjM/OneBoardStoreProbe.app。该包仅供隔离验证。历史包不能替代本次产物。

|项目|实际结果|
|---|---|
|商店|宿主、16 个模块、严格签名及导入检查通过。7 项 Swift Testing 和 5 项快捷键 XCTest 通过。第二轮旧包按新门禁复验失败，旧宿主仍有受限导入，记录在 .build-work/mas/previous-rejection.log|
|官网|宿主开发构建通过，6 项 Swift Testing 和 13 项 XCTest 通过，涵盖快捷键、进程、更新协调器及安装器。nm 仍检出 AX、事件投递、事件过滤与 NSTask，默认分发配置未修改|
|双端插件场景|两端均通过。构造滚轮事件直接验证反转函数及旁路条件，无事件投递。模拟窗口号变化、空标题、私密标题、密码管理器、自身、排除应用和安全输入。未创建真实全局过滤器、采集画面或访问密钥|
|发布|返回 1。缺官网和商店发行签名、真机与性能基准。其它会话中途启动过编译，本入口在模块之间等待。仍需单独安排不受干扰的验收窗口|

后续按第四轮当前账户隔离流程，使用外接鼠标和触控板，在不触及真实文件或当前权限的情况下由测试用户分别批准或拒绝录屏、麦克风等权限。先验证商店沙盒下全局过滤器实际返回值及方向，再决定跨应用平滑滚动实现。只有架构和权限证据足够时再开放相应功能。远控另等原窗口可复现提交。

补验官网 MouseScrolling、Launcher 默认 -O 构建和 ad hoc 严格验签均通过，输出 .build-work/mas/web3.F8xZdZhA。两者保留原 AX 查询和事件过滤符号。未用官网发布证书、未生成 DMG、未安装。文档、本地化、脚本语法与 git diff --check 通过。

## 第四轮 M1、M2、M5 当前账户隔离与模块实际加载

按用户最新要求使用当前账户，不另建或切换账户。保持独立实验标识及沙盒，使用合成样本。正常使用期间不启动 OneBoard，不获取键鼠、麦克风、屏幕或剪贴板内容。

### 第三轮结果修正

第三轮通过的是 ad hoc 签名、静态依赖和检查器进程内的 dlopen_preflight。用同样启用强化运行时的独立进程实际加载时，第一个 AIHub 即报 NSCocoaErrorDomain 3588，系统提示加载方与模块的 Team ID 不匹配。旧包不用于交互验收。[Apple 库验证说明](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation) 解释同团队约束。保持库验证开启，禁止用关闭验证的权限解决。

### 测试包准备

- [测试包脚本](../../script/prepare_store_test.py) 只接受本工作树 .build-work/mas/probe.*/OneBoardStoreProbe.app。使用 `python3 -B script/prepare_store_test.py <实验包路径> --wait 900`，核对原包及官网应用签名，从本机已有 Apple Development 身份中匹配唯一同团队身份。在独立缓存中重新签名模块、测试副本及加载检查器。不会更改证书、账户、官网包或原始实验包。
- [加载检查器](../../script/tests/store_module_loading.swift) 使用 Foundation 的 Bundle.loadAndReturnError 在同一进程逐一加载，核对 NSPrincipalClass 唯一性、所属 bundle、配置及启停方法。检查器不实例化、不激活插件，没有模拟沙盒授权或启动 GUI。
- 测试副本包含 Start.command、两个无联网脚本的滚动和隐私样本及操作说明。入口要求创建副本的用户、前台会话、个人目录、所有权、包标识、签名和 CDHash 均匹配。默认和 --check 均不启动。直接双击 app 不经过该脚本，空闲时使用 Start.command --launch，检测到同账户 OneBoard 进程即终止启动。测试前关闭其他应用中的真实内容。若系统拦截，保留提示，不绕过安全设置。

### 第四轮实测记录

|检查|结果|
|---|---|
|账户隔离|按最新要求移除临时测试账户和个人文件夹，实际复核记录、原路径和默认归档路径均不存在。未创建共享交接目录。以后只用当前账户的独立测试副本|
|负例|原第三轮 ad hoc 实验包由强化运行时检查器加载失败，见 .build-work/mas/load-check.log。第三轮构建、单测结果仍有效，不可据此推断动态装载成功|
|本机加载|使用第三轮原始实验包作为输入，本轮单独签名，输出 .build-work/mas/test-kit.yarawn2j/OneBoardTest，记录 .build-work/mas/current-kit.log。16/16 在同一强化运行时检查进程实际加载通过，入口类型、来源和方法核对通过。检查器、实验宿主、16 个模块与本机官网版团队一致。复验签名、权限、受限符号及原包资源一致性通过|
|启动保护|实测 Start.command 默认和 --check 均只核验，未启动应用。未执行 --launch。测试副本没有正式 App ID、发行签名或正式描述文件，尚未验证沙盒容器、钥匙串、模块激活、键鼠与用户授权|
|工程检查|脚本测试 3 组、文档、本地化、git diff --check 通过。本轮工作摘要 27c0ac7aaadaa8de1138250a0c40f945a40e785c0b860fe622e8ed85e9c2e435。应用及插件源码沿用第三轮；未重跑全量发布门禁，发布仍阻断。未更改、安装或重启官网应用|

下一步在用户明确空闲且同账户无 OneBoard 运行时，先验宿主启动、模块清单和逐项启停，再按第三轮矩阵实测。正常工作时不占用桌面。远控等原窗口提交后再接入，保留完整键鼠目标。
