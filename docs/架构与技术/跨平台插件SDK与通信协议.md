# OneBoard 跨平台插件 SDK 与通信协议

本文档定义 OneBoard 跨平台插件的**分层代码复用目录规范、`manifest.json` v2 向后兼容扩展、务实三级按需运行时生命周期、五类跨层/跨进程通信通道（含共享内存零拷贝）以及细粒度权限安全隔离体系**。

---

## 1. 插件目录结构与复用率口径

为实现“业务规则只写一次，平台只写原生系统适配与 UI”，插件目录统一演进为以下结构（取代“双端各写一套完整插件”的孤岛模式）：

```text
Plugins/com.oneboard.plugin.example/
├── manifest.json             # 唯一元数据清单（向后兼容 v2 规范并扩展加载分级与资源预算）
├── core/                     # [共享] Rust 领域逻辑 / 数据结构 / 校验 / 搜索与去重规则
├── macos/                    # [原生] Swift UI + Apple 系统 API 适配（产出 .bundle）
├── windows/                  # [原生] C# (.NET 10) WPF UI + Win32/WGC 适配（产出 .dll）
├── previews/                 # 共享插件市场预览图
└── README.md
```

### 1.1 跨平台代码复用率统计口径

| 层级 | 目标复用策略 | 说明 |
| :--- | :--- | :--- |
| **领域模型 / 数据协议 (DTO)** | **100% 共享** | 定义于 `CoreRust/crates/oneboard-contracts`，自动生成 Swift 与 C# 绑定 |
| **文本、加密、哈希、序列化与同步规则** | **100% 共享** | 单点维护于 `CoreRust`，禁止双端重复实现业务逻辑 |
| **去重、检索排序与规则匹配引擎** | **尽可能 100% 共享** | 如剪贴板去重、命令拼音权重计算、抓包断点/Mock 规则匹配 |
| **系统调用 / 截图采集 / 通知 / 托盘** | **0%（100% 平台原生）** | 尊重平台差异（`ScreenCaptureKit` vs `WGC/DXGI`），不强行抽象牺牲性能 |
| **UI 视图与交互动效** | **0%（100% 平台原生）** | SwiftUI/AppKit 与 WPF/Fluent 各自发挥原生体验 |

---

## 2. `manifest.json` v2 向后兼容扩展规范

不拆碎现有 `manifest.json`，直接在现有 `pluginApiVersion: 2` 规范（参见 [PluginManifest.swift](../../OneBoard/Core/Plugins/PluginManifest.swift) 的 `OneBoardLossyCodableArray` 前向兼容设计）上扩充跨平台调度字段，保证老版本 macOS 客户端可正常解析不崩溃：

```json
{
  "id": "com.oneboard.plugin.screenshot",
  "name": "截图与标注",
  "version": "1.2.0",
  "pluginApiVersion": 2,
  "minHostVersion": "1.2.0",
  "kind": "nativeBundle",
  "tier": "hot",
  "resourceBudget": {
    "maxMemoryMB": 80,
    "idleTimeoutSec": 60,
    "maxConcurrentTasks": 2
  },
  "platforms": {
    "macos": {
      "entry": "Screenshot.bundle",
      "minOsVersion": "15.0"
    },
    "windows": {
      "entry": "OneBoard.Plugin.Screenshot.dll",
      "minOsVersion": "10.0.22000"
    }
  },
  "permissions": ["screenRecording", "clipboard.write", "notifications"]
}
```

- `tier`（插件加载级别）：`"hot"` | `"lazy"` | `"isolatedProcess"`（缺省默认 `"lazy"`）。
- `resourceBudget`：供宿主 `ResourceManager` 执行内存水位告警、空闲超时回收与并发限流。
- `platforms`：明确支持平台与各自二进制入口；若某插件不支持当前 OS（如 `mouse-scrolling` 无 `windows` 节点），插件市场索引自动过滤隐藏。

---

## 3. 务实三级按需运行时与生命周期

无论是 macOS 的 `.bundle` 还是 Windows 的 WPF `.dll`，**进程内 UI 动态库一旦加载，运行时强行 `dlclose` 或卸载已注册全局 XAML 资源的 `AssemblyLoadContext` 极易引发崩溃**。因此采用务实三级制：

```mermaid
stateDiagram-v2
    [*] --> Registered: "启动仅解析 manifest.json (零代码加载)"
    Registered --> Loaded: "hot 轻量预热 / lazy 首次触发加载"
    Loaded --> Active: "打开窗口或执行动作"
    Active --> Suspended: "关闭窗口: 销毁 View/ViewModel 与有界缓存"
    Suspended --> Active: "再次触发瞬间复用"
    Registered --> ProcessRunning: "isolatedProcess 按需拉起独立子进程"
    ProcessRunning --> Terminated: "空闲超时 TTL 或停止动作: OS 100% 回收物理内存"
    Terminated --> ProcessRunning: "下次使用时重新拉起"
```

| 级别 | 适用对象 | 启动开销 | 内存回收策略 |
| :--- | :--- | :--- | :--- |
| **`hot`** | `clipboard`、`launcher`、`screenshot` 热键 | 仅注册轻量化系统监听/全局热键，**不提前构建 UI 树** | 关闭浮窗立即销毁 View、位图与临时缓冲 |
| **`lazy`** | `text-tools`、`file-staging`、`todo`、`calendar`、`gateway`、`theme-studio`、`system-status` | 启动时 **0 加载**（仅元数据入库） | 首次打开加载，关闭窗口宽限期后释放视图对象与缓存 |
| **`isolatedProcess`** | `ai-hub` 代理、`network-capture`、`local-intelligence` (LLM/OCR/索引)、及高风险/第三方外部插件 | 启动时 **0 加载** | 运行在独立子进程，**空闲超时或手动停止即退出进程，OS 100% 物理回收内存** |

---

## 4. 五类跨层与跨进程通信通道

禁止将所有调用一律塞进同步 FFI 或用高开销 JSON/Base64 来回拷贝大数据：

| 通信方式 | 适用场景 | 协议与约束 |
| :--- | :--- | :--- |
| **1. `C-ABI / P/Invoke`** | 高频、低延迟同步调用（< 1ms），如文本编解码、哈希去重、拼音评分 | 由 `oneboard-ffi` (`csbindgen` + C Header) 生成强类型绑定，严格控制跨边界内存所有权释放 |
| **2. `Async Task Bridge`** | 中耗时异步任务（文件扫描、WebDAV 同步） | 统一由 `ResourceManager.TaskScheduler` 托管，强制带 `CancellationToken` 与进度回调 |
| **3. `Domain EventBus`** | 宿主与插件间的松耦合状态通知 | 统一事件名：`ClipboardChanged`、`ScreenshotCaptured`、`PluginActivated`、`ResourcePressure`、`NetworkCaptured`、`TaskCompleted` |
| **4. `Local IPC`** | 宿主与独立引擎进程（`oneboard-proxy`、`oneboard-capture`、`llama.cpp`、OCR）通信 | Windows 使用 **Named Pipes**，macOS 使用 **Unix Domain Socket**，传输轻量控制信令与流式增量结果 |
| **5. `Shared Memory`** | **大型图像（4K/8K 截图、ScreenMemory 帧）与大块二进制数据** | 宿主写入内存映射文件（`MemoryMappedFile` / `shm_open`），仅通过 IPC 传递共享区句柄与租约 ID；OCR/标注处理完毕立即释放租约，**严禁字节数组多级复制或 Base64 编码中转** |

---

## 5. 细粒度权限与安全隔离矩阵

插件不能默认拥有宿主全部系统权限。安装前必须解析权限声明并向用户显式授权，运行时由宿主安全守卫按最小权限拦截：

| 权限声明 | 风险级别 | 管控范围与隔离要求 |
| :--- | :---: | :--- |
| `notifications` / `launcher.commands` | 低 | 仅允许在宿主受控容器内发通知、注册命令面板条目 |
| `clipboard.read` / `clipboard.write` | 中 | 仅放行显式授权插件读取/写入剪贴板历史或系统剪贴板 |
| `filesystem.selected` | 中 | 默认仅允许访问插件自有沙箱目录与用户显式选中的文件路径 |
| `network` / `localNetwork` | 中 | 受声明域名或本地回环端口策略约束，记录诊断日志 |
| `screenRecording` / `accessibility` | 高 | 需用户显式二次授权；涉及后台采集必须显示可见状态指示 |
| `shell` / `fullDiskAccess` / `automation` | 高 | **高危与不可信第三方插件强制运行于 `isolatedProcess` 或 JS 沙箱**，禁止直接注入宿主进程内存 |

[返回架构与技术](README.md) · [查看跨平台架构总纲](Windows端跨平台架构与实施方案.md)

## 6. 开发测试接口

遵循[测试组织约定](../../AGENTS.md#测试组织)及[覆盖清单](MCP全功能自动化覆盖清单.md)。新增功能在业务层提供可调用动作、只读快照、明确错误以及取消和停用处理。将时钟、数据库、偏好、文件权限、外部服务和同步作为依赖注入。界面、快捷键和测试调用同一实现。测试替身只替换依赖，不复制业务算法。

1. 独立测试目标显式引入 [PluginTestSupport.swift](../../Plugins/_SDK/Testing/PluginTestSupport.swift)，在测试编译时定义 `ONEBOARD_SDK_TESTING`。按插件定义 `Action`、`Result` 和可比较的 `State`。用 `perform` 调用真实命令，用 `snapshot` 核对结果和副作用，用 `stop` 验证取消、拒绝旧回调和释放。保留用户界面已有调用方式。
2. 测试宿主在启动前生成独立 UUID 和空私有目录，注入临时库、偏好、文件夹和替身。`OneBoardPluginTestFiles` 负责检查目录及派生路径。宿主必须另行限制进程对真实文件、钥匙串、网络、通知、剪贴板和同步服务的访问。写入前后核对状态，模拟退出后检查事务和未完成任务，只清理本次目录。
3. [可运行样例](../../script/tests/mcp_sdk_sample.swift)使用 JavaScriptCore 加载[模板原命令](../../Plugins/_Templates/sample-js-plugin/main.js)，注入内存剪贴板与临时设置，验证成功、拒权、停用和中断回滚。运行 `python3 script/tests/test_mcp_sdk.py`。此用例验证测试适配方式，不具备第三方插件生产准入效力。
4. 正式原生协议继续保留可选 `performAutomation:requestJSON:beginCommit:completion:` 与 `cancelAutomation:`。`automation.contractVersion` 和 `actions` 只声明能力。旧插件、未知版本、未批准提供方、JS、开发链接、缺签名或缺隔离时不注册新工具，已有合法 UI 与命令沿用原路由。进程内原生代码需匹配宿主签名团队，市场与清单的团队约束共同生效。
5. [原生示例](../../Plugins/_Templates/sample-native-plugin/README.md)在独立沙箱中验证好坏签名、异步结果、并发上限、取消、升级、卸载、回退及旧命令。对照正式代理的工具列表、实际调用拒绝和撤销后的游标。保留空权限示例，不装入用户目录。将多阶段测试值交给[临时句柄](../../Plugins/_SDK/Testing/README.md)，每步重新核验主体、连接和授权，禁止跨会话传递文件路径或清理指令。
