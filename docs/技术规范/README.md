# 技术规范

## 架构入口

目录与模块职责统一见[工程结构](../../OneBoard/README.md)，各模块 README 维护主要文件和协作边界。本页不重复源码目录树。

- OneBoard 可执行程序保持极简，`OneBoardCore` 提供底层基础设施，`OneBoardKit` 组装 App、Core、Shared 与功能模块。
- CryptoBridge 是独立 C target；Finder 扩展、文件夹预览扩展、小组件和 Rust 代理通过发布脚本构建为各自产物。
- 数据库及迁移集中在 Core/Database，业务通过对应 Repository/Store 访问；保持既有事务与兼容边界。
- View 负责展示，ViewModel 协调状态，Service 负责执行和外部接口。小模块可平铺，不为层级而增加空目录或抽象。
- 异步任务应校验当前会话或配置身份，避免过期结果覆盖新状态；具体取消和持久化要求按专题约束执行。

## 按任务查阅

[工程约束索引](../工程约束/README.md) 是具体功能规则的唯一维护位置，协议和算法范围见[文本与开发工具](../文本与开发工具/README.md)。

[UI 组件库与图标库参考](UI图标与组件库.md)汇总可复用的组件、动效与图标资源；[截图开源参考](截图开源参考.md)和[鼠标滚动开源参考](鼠标滚动开源参考.md)是选型资料，均不替代当前实现与验收结果。

构建、签名及源码分发见[打包与修复流程](../打包与修复流程/README.md)。不要在技术规范中按日期堆叠修复经过。

## 微内核与插件化演进目标（规划基线）

为控制单体应用体积、常驻内存与设置膨胀并开放用户自主扩展，OneBoard 规划向**极简宿主内核 + 双轨插件运行时 + 零运维插件市场**演进。完整设计见[下一代智能与效率能力演进方案（模块五）](../方案设计/下一代智能与效率能力演进方案.md)，交互原型已沉淀在[原型样板间](../原型样板间/README.md)（`--surface settings --tab plugins`，含已安装 / 插件市场 / 开发者三子页）。

### 现有代码底座

- [FeaturePlugin.swift](../../OneBoard/Core/Utilities/FeaturePlugin.swift)：已定义 `OneBoardDomainEvent`、`DomainEventBus`、`OneBoardFeaturePlugin` 与 `FeaturePluginRegistry`；
- [OneBoardPluginsBootstrap.swift](../../OneBoard/App/OneBoardPluginsBootstrap.swift) 与 [OneBoardModuleHooksBootstrap.swift](../../OneBoard/App/OneBoardModuleHooksBootstrap.swift)：现有微内核装配与跨模块钩子入口。

### 本体与插件边界

| 归属层级 | 包含模块 | 运行形态与约束 |
| --- | --- | --- |
| **本体自带（不可卸载）** | `App` 宿主外壳、`OneBoardCore`、`OneBoardPersistence`、`OneBoardDesignSystem`、`Launcher`（命令面板骨架）、通用/快捷键/权限/数据设置、插件管理与插件市场、`Updates`、`CloudSync`（核心同步底座） | 宿主内核，不静态捆绑重型业务依赖 |
| **默认预装（可停用/卸载）** | `Clipboard`（剪贴板） | 首次安装默认启用，同时作为领域事件源供插件订阅 |
| **官方重型插件（按稳定性剥离）** | `NetworkCapture`、`Screenshot`、`ScreenRecording`、`LocalIntelligence` + `ScreenMemory` | **轨道 2 原生进程**：剥离顺序先 `NetworkCapture` → 再 `Screenshot`/`ScreenRecording` → 高频迭代的回想与本地智能延后 |
| **官方日常与系统插件** | `TextTools`、`Todo`、`Calendar`、`FileStaging`、`MouseScrolling`、`SystemStatus`、`Gateway`、`AppUninstaller` | 纯工具优先**轨道 1 JS 轻量**，涉及系统级监听/捕获的走**轨道 2 原生进程** |
| **AI 客户端与账号插件** | `AIModels`、`CodexAccounts`、`DeepSeekAccounts`、`GeminiAccounts`、`WorkBuddyAccounts` | 宿主保留统一 AI 路由抽象（`AIProviderRegistry`），各厂商适配器以插件形态按需安装（注意与 Cargo 独立构建的 `ProxyRuntime` 边界） |
| **系统扩展（轻量空壳）** | `OneBoardWidgets.appex`、`FinderSync`、`FolderPreviewExtension` | 受 macOS 机制限制随 `.app` 打包，读取 App Group `group.com.oneboard.shared` 的 `oneboard.plugins.enabled_ids` 动态控制入口显隐 |

### 强制技术约束（实现与评审红线）

1. **禁止第三方 `dlopen` / `.dylib`**：macOS 下不加载第三方 Swift 动态库（避免 Swift ABI 强绑定、Hardened Runtime 公证风险与进程崩溃传播）。
2. **双轨运行时与隔离前提**：
   - **轨道 1（JS 轻量插件）**：基于 `JavaScriptCore` 运行 `manifest.json + dist/index.js`，UI 通过声明式 JSON 交由宿主 `OneBoardDesignSystem` 原生 SwiftUI 渲染；因 JSCore 无公开同步中断 API，必须跑在独立子进程/XPC 或强制异步协作取消协议；
   - **轨道 2（原生独立进程插件）**：独立 `.oneboardplugin` bundle，由宿主通过 `Process` 按需拉起托管（附父进程退出守护，**不使用 `SMAppService` 注册动态插件**），经 `Run/<plugin-id>.sock` 走 JSON-RPC 2.0。
   - **v2 补充形态（签名原生 `.bundle`）**：`kind = nativeBundle` 时先做 `codesign` 校验与 Team ID 同源校验，再 `Bundle.loadAndReturnError()` 并调用 `OneBoardNativePluginEntryPoint.activate()`/`deactivate()`；仅限官方同 Team ID 签名产物，不加载未签名或三方 `dylib`。
3. **TCC 权限与安全红线**：
   - 屏幕录制、辅助功能等 TCC 权限由宿主本体统一持有并经受控 IPC 转发，避免多 bundle 重复授权；卸载插件时**严禁对宿主 bundle ID 执行 `tccutil`**；不新增系统输入监控权限。
   - 插件本体存 `Application Support/OneBoard/Plugins/<id>/`（卸载必删），数据存 `PluginData/<id>/`（卸载可选清理）；Bridge API 强制按 `manifest.json`（必含 `apiVersion`）最小权限校验，`http.fetch` 需防 SSRF 并校验重定向后最终域名，**永不向插件暴露 API Key 或 Keychain 凭据**。
   - 分发与兜底：市场包除 `SHA-256` 外需 Ed25519/Sigstore 验签（轨道 2 叠加 `codesign` + Team ID 校验），支持 `revoked` 远程撤回、入口数量预算与安全模式（按住 `Option` 或 3 分钟内崩溃两次禁用第三方插件）。
4. **分阶段演进顺序（`P5-A`–`P5-D`）**：`P5-A`（`FeaturePluginRegistry` 支持按 `pluginID` 独立启停/令牌回收 + 22 模块逻辑懒加载）→ `P5-B`（轨道 2 试点：先 `NetworkCapture` 再 `Screenshot`/`ScreenRecording`，打通 IPC 事件与宿主 TCC 转发）→ `P5-C`（轨道 1 JSCore 隔离运行时 + 声明式渲染器 + 验签/撤回/安全模式市场 MVP）→ `P5-D`（本地热重载、开发者文档与 `WLJDSG/OneBoard-Plugins` 社区 PR 流水线）。
5. **插件启用态是唯一可见性来源**：未安装或未启用的插件，其页面、菜单、快捷键、系统扩展入口与「授权」页权限行必须全部不可见，也不主动申请对应 TCC 权限；强依赖按 `requiredPluginIDs` 级联（禁用/卸载前置即级联禁用/卸载依赖方，启用依赖方时提示补齐前置），松耦合能力经 `isCapabilityAvailable(_:)` 动态降级隐藏，互不强绑。
