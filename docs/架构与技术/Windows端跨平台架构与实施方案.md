# OneBoard Windows 端与跨平台底层架构实施方案

本文档为 OneBoard 跨平台底层架构总纲与 Windows 客户端落地规范。目标是将 OneBoard 从“macOS 单端工具”升级为 **双端同源、业务规则只维护一次、三级按需加载、统一资源调度与全周期性能门禁** 的跨平台桌面运行平台，并面向 **Windows 11（x64 & ARM64）** 交付原生体验客户端。

配套专题规范（每条细则只维护一处，不重复抄写）：
- 性能预算、内存水位与 `ResourceManager` 设计：[跨平台性能与资源管理规范](跨平台性能与资源管理规范.md)
- 插件分层复用、清单扩展、通信通道与权限隔离：[跨平台插件 SDK 与通信协议](跨平台插件SDK与通信协议.md)
- Benchmark 工具链、指标基线与 CI 门禁：[跨平台性能基准与回归测试](跨平台性能基准与回归测试.md)
- 接手落地与 Phase 0→5 推进清单：[Windows 端开发交接文档](Windows端开发交接文档.md)

---

## 1. 核心架构决策总览（已冻结）

| 决策维度 | 最终锁定方案 |
| :--- | :--- |
| **定位与推进路线** | **双端同步重构（Phase 0 → Phase 5）**：先建立性能基准、共享领域内核与运行时契约，macOS 存量核心逻辑先行抽离验证，再推进 Windows 宿主与全量插件落地 |
| **整体技术架构** | **共享轻量 Rust 领域内核 (`CoreRust/crates/`) + 独立高负载引擎进程 (`CoreRust/engines/`) + 平台原生宿主与适配层（macOS Swift / Windows C# `.NET 10 LTS`）** |
| **Windows UI 与系统支持** | **`.NET 10 LTS` + WPF + WPF-UI（Fluent）**；以 **Windows 11 (x64 & ARM64)** 为主力验证平台，明确 **Windows 10 22H2 (ESU)** 为有限兼容边界（不承诺 Win10 旧版本全覆盖） |
| **插件运行时模型** | **务实三级按需制**：`hot`（高频轻量监听预热，窗口关闭释放 UI）/`lazy`（启动仅读清单零加载，首次触发加载，关闭窗口释放视图与缓存）/`isolatedProcess`（重型引擎与高危插件强制独立子进程，空闲超时退出实现 OS 级 100% 内存归零） |
| **资源与数据基础设施** | 宿主内置统一 **`ResourceManager`**（CPU/IO 优先级、内存水位、任务背压、子进程 TTL 回收、电池降级）、统一 **SQLite WAL 单写队列 + FTS5 + 外部 BlobStorage** 及统一 **`EventBus` + 共享内存零拷贝大图通道** |
| **网络抓包引擎** | **一步到位纯 Rust 独立进程 `Capture Engine`**（基于 `hudsucker`/`hyper`/`rustls`），双端彻底移除 `mitmproxy`/Python 运行时依赖，抓包态内存 10–15MB、停止即退出归零 |
| **M 系芯片能力替代** | 本地推理：**独立进程 `llama.cpp`（CUDA → Vulkan → CPU 自动探测）+ 自动发现本机 Ollama/LM Studio**；语义嵌入：**ONNX Runtime (DirectML/CPU)**；离线 OCR：**独立进程 RapidOCR (PaddleOCR v4 ONNX) + WinRT OCR 零下载兜底**（须经基准测试校验精度与耗时） |
| **功能裁剪原则** | 1.0 尽量全量对齐两端通用刚需，**坚决剔除纯 macOS 痛点**（不做 `mouse-scrolling`、`app-uninstaller`、`FinderSync`、`FolderPreviewExtension`、`Widgets` 及插件内 macOS 专属形态） |
| **代码与发布三仓拓扑** | **同仓库 Monorepo，保持现有 3 仓不增仓**：`WLJDSG/OneBoard`（源码）、`WLJDSG/OneBoard-Releases`（macOS 维持 `v*` + `releases.json`，Win 新增 `win-v*` + `releases-windows.json`）、`WLJDSG/OneBoard-Plugins`（macOS 维持 `catalog.json`，Win 新增 `catalog-windows.json`，共用 Ed25519 公私钥） |
| **安装包与跨端同步** | 分发：**Inno Setup (`.exe` 每用户免管理员安装 + 自动更新) + 绿色便携版 `.zip`**（基础包 30–50MB，模型与运行时按需下载）；同步：**`CoreRust` 跨端 WebDAV（增量同步、冲突解决、断点续传）+ 加密 `.obbackup` 导入/导出** |
| **M3 单机开发测试** | **本机 VMware Fusion Pro (免费) / Parallels 跑 Win11 ARM64 日常开发 + GitHub Actions `windows-latest` 自动构建与回归测试 + 发版前按需租用云端 Windows x64/GPU 桌面真机验收** |

---

## 2. 分层系统架构与职责边界

核心原则：**业务规则共享，系统能力原生，界面体验独立；宿主不承担所有工作，Rust 进程内内核不承担重型算力，插件不无条件常驻。**

```mermaid
flowchart TB
    subgraph AppLayer["应用与原生体验层 (Platform Native UI & OS Adapters)"]
        MacApp["macOS Host & Adapters<br/>Swift · SwiftUI/AppKit · ScreenCaptureKit · Vision"]
        WinApp["Windows Host & Adapters<br/>C# (.NET 10 LTS) · WPF · Win32 · WGC/DXGI"]
    end

    subgraph RuntimeInfra["宿主运行时基础设施 (Host Runtime Infrastructure)"]
        PluginLoader["三级插件加载器<br/>hot · lazy · isolatedProcess"]
        ResMgr["统一资源与功耗调度器 (ResourceManager)<br/>CPU/IO优先级 · 内存水位 · 并发背压 · 电池降级"]
        EventBus["统一事件总线 & 零拷贝通道<br/>EventBus · C-ABI · IPC · Shared Memory"]
        DataInfra["统一 SQLite 数据底座<br/>WAL单写队列 · 批量事务 · FTS5 · Blob落盘 · 有界缓存"]
    end

    subgraph DomainCore["共享领域内核 (CoreRust · 进程内轻量 FFI)"]
        TextCore["Text & Crypto Core"]
        DataCore["Domain Models & Dedup/Search Rules"]
        SyncCore["WebDAV & .obbackup Sync Core<br/>增量同步 · 冲突解决 · 断点续传"]
    end

    subgraph HeavyEngines["独立高负载引擎进程 (On-Demand Sidecar Engines · 不用即退 0 常驻)"]
        ProxyEng["Rust Proxy Engine<br/>(oneboard-proxy)"]
        CaptureEng["纯 Rust Capture Engine<br/>(hudsucker/rustls MITM)"]
        LLMEng["LLM & Embedding Engine<br/>(llama.cpp / MLX / ONNX)"]
        OCREng["OCR & Indexing Worker<br/>(RapidOCR / Full-Disk Indexer)"]
    end

    MacApp --> RuntimeInfra
    WinApp --> RuntimeInfra
    RuntimeInfra -->|"低延迟同步 C-ABI"| DomainCore
    RuntimeInfra <-->|"IPC + Shared Memory (大图/流零拷贝)"| HeavyEngines
```

### 2.1 三仓发布拓扑（对存量 macOS 零破坏）

```mermaid
flowchart LR
    subgraph Repo1["WLJDSG/OneBoard (Monorepo)"]
        CoreRust["CoreRust/ (领域内核 + 独立引擎源码)"]
        MacSrc["OneBoard/ (macOS Swift 宿主)"]
        WinSrc["OneBoardWin/ (Windows .NET 10 WPF 宿主)"]
        PlugSrc["Plugins/ (manifest + core + macos + windows)"]
    end

    subgraph Repo2["WLJDSG/OneBoard-Releases"]
        MacRel["vX.Y.Z · OneBoard.dmg<br/>releases.json (macOS 兼容)"]
        WinRel["win-vX.Y.Z · Setup-x64/arm64.exe<br/>releases-windows.json"]
    end

    subgraph Repo3["WLJDSG/OneBoard-Plugins (共用 Ed25519 密钥)"]
        MacCat["catalog.json · *.obplugin.zip"]
        WinCat["catalog-windows.json · *.obplugin-win-*.zip"]
    end

    MacSrc -->|"script/release_github.sh"| MacRel
    WinSrc -->|"GitHub Actions windows-latest"| WinRel
    PlugSrc -->|"script/release_plugins.sh"| MacCat
    PlugSrc -->|"GitHub Actions windows-latest"| WinCat
```

### 2.2 Monorepo 目录规划

```text
OneBoard/                           # 仓库根 (WLJDSG/OneBoard)
├── CoreRust/                       # [NEW] 跨平台 Rust Cargo Workspace
│   ├── Cargo.toml
│   ├── crates/                     # 进程内轻量共享领域内核（编译为动态库）
│   │   ├── oneboard-contracts/     # 跨平台统一 DTO、错误码、权限与事件协议
│   │   ├── oneboard-text-core/     # JSON/JWT/编解码/哈希/加密/模板变量引擎
│   │   ├── oneboard-data-core/     # 领域模型、剪贴板去重、搜索评分与 SQLite 迁移/查询核心
│   │   ├── oneboard-sync-core/     # WebDAV 增量同步、冲突解决、断点续传与加密 .obbackup
│   │   └── oneboard-ffi/           # C-ABI 导出（csbindgen 生成 C# 绑定 + C Header 供 Swift 调用）
│   ├── engines/                    # 独立高负载子进程二进制（按需启停，空闲退出 0 常驻）
│   │   ├── oneboard-proxy/         # 迁入并统一现有 ai-hub/ProxyRuntime
│   │   ├── oneboard-capture/       # 纯 Rust MITM 抓包、断点与 Mock 引擎（替代 mitmproxy）
│   │   └── oneboard-indexer/       # 低优先级全盘文件扫描与 FTS/向量写入 Worker
│   ├── benches/                    # Criterion 微基准性能套件
│   └── README.md
├── OneBoard/                       # [EXISTING] macOS SwiftPM 宿主工程（Phase 1 起渐进接入 CoreRust）
├── OneBoardWin/                    # [NEW] Windows .NET 10 LTS + WPF 解决方案
│   ├── OneBoardWin.sln
│   ├── src/
│   │   ├── OneBoard.App/           # 托盘入口、单实例锁、全局热键、自动更新、PerMonitorV2 清单
│   │   ├── OneBoard.Runtime/       # ResourceManager、三级插件加载器、EventBus、IPC/SharedMemory
│   │   ├── OneBoard.Data/          # 统一 SQLite WAL 单写队列、BlobStorage、有界缓存与 FTS5
│   │   ├── OneBoard.NativeBridge/  # CoreRust P/Invoke 绑定 + Win32/WGC/DXGI 平台适配器
│   │   ├── OneBoard.DesignSystem/  # WPF-UI 紧凑主题、无边框磨砂浮窗基类、全局隐藏滚动条
│   │   └── OneBoard.PluginSDK/     # Windows 插件契约接口与权限守卫
│   ├── installer/                  # Inno Setup (.iss) 每用户安装脚本与便携版打包脚本
│   ├── benchmarks/                 # BenchmarkDotNet 性能基准工程
│   └── tests/                      # xUnit 单元测试、FFI 契约测试与内存泄漏回归测试
├── Plugins/                        # [EXISTING] 官方插件源码（向 core + macos + windows 演进）
│   ├── _SDK/                       # macOS 原生桥接 SDK
│   ├── com.oneboard.plugin.*/      # 统一扩展版 manifest.json + core/ + macos/ + windows/
│   └── CHANGELOG.md
└── .github/workflows/              # [NEW] CI 构建、基准回归、Windows 发版与插件发布流水线
```

> **对存量 macOS 用户的零破坏红线**：`OneBoard-Releases` 的 `releases.json` 与 `OneBoard-Plugins` 的 `catalog.json` 既有字段和下载路径保持 100% 向后兼容；`manifest.json` 扩展字段依赖现有 `OneBoardLossyCodableArray` 前向兼容，老版本 macOS 客户端不报错。

---

## 3. 功能裁剪与形态适配清单

### 3.1 纯 macOS 痛点 —— Windows 端直接剔除（不做）

| 模块 / 能力 | 为什么 macOS 需要 | 为什么 Windows 不做 | 处理方式 |
| :--- | :--- | :--- | :--- |
| **`mouse-scrolling`**（鼠标平滑滚动与方向） | macOS 强绑定外接鼠标与触控板同向且阶梯滚动卡顿 | Windows 鼠标与触控板方向天然独立且自带平滑滚动 | **直接剔除** |
| **`app-uninstaller`**（应用卸载残留清理） | macOS 拖废纸篓卸载易漏删目录与 TCC 权限 | Windows 已有标准安装/卸载体系，1.0 明确不纳入 | **直接剔除** |
| **`FinderSync`**（右键新建文件） | Finder 右键默认无新建文本文档 | Windows 资源管理器右键原生自带「新建」 | **直接剔除** |
| **`FolderPreviewExtension`**（空格预览文件夹） | macOS Quick Look 不支持展开浏览文件夹 | Windows 无空格预览心智，且自带右侧预览窗格 | **直接剔除** |
| **`Widgets`**（桌面小组件） | macOS 桌面小组件常驻桌面 | Win11 小组件板生态极弱且入口隐蔽 | **直接剔除** |

### 3.2 裁剪 macOS 专属子功能，按 Windows 原生习惯适配

| 插件 | 剔除的 macOS 专属子功能 | Windows 1.0 正确形态 | 加载级别 |
| :--- | :--- | :--- | :---: |
| **`launcher`** | 剔除**全屏磨砂启动台** & **四指捏合手势** | 仅保留**全局居中命令面板**（拼音模糊匹配、Windows Search / 可选 Everything SDK 极速搜文件、内联工具与插件动作） | `hot` |
| **`file-staging`** | 剔除**顶部刘海灵动岛**形态（会遮挡最大化窗口标签页与标题栏） | 改为**屏幕左/右边缘磁吸抽屉**（Explorer `FileDrop` 拖入拖出自动滑出）+ 批量处理 + 局域网扫码互传 | `lazy` |
| **`system-status`** | 剔除 **Apple 多设备电量** | 保留**悬浮/托盘实时网速、CPU/内存/GPU/电池监控**（`PDH`/`IPHelper`/`WMI`）+ **端口进程急救箱**（`GetExtendedTcpTable`） | `lazy` |
| **`todo` / `calendar`** | 剔除 **Apple 提醒事项 / Apple 日历 / iCloud 同步** | SQLite 本地存储 + **农历/法定节假日调休/倒数日** + Windows Toast 提醒 + CalDAV/ICS 订阅 | `lazy` |

### 3.3 两端真刚需 —— 100% 保留迁移

| 模块 / 插件 | 跨平台共享核心（Rust） | Windows 1.0 平台适配要点 | 加载级别 |
| :--- | :--- | :--- | :---: |
| **宿主微内核** | 同步引擎、配置协议、加解密、验签模型 | `H.NotifyIcon.Wpf` 托盘、单实例互斥、全局热键、`ResourceManager`、三级插件运行时、自动更新 | 常驻基座 |
| **`clipboard`** | 数据模型、内容哈希去重、搜索/过滤规则、模板渲染 | Win32 `AddClipboardFormatListener` 事件驱动监听（0 轮询）、顶部速览条、按需拉起 OCR | `hot` |
| **`screenshot`** | 标注图元模型、步骤指南导出、翻译协议 | WGC / DXGI 抓屏与录屏、Per-Monitor V2 DPI 物理像素标注浮窗、共享内存零拷贝传 OCR | `hot`（热键常驻，浮窗按需销毁） |
| **`ai-hub`** | 供应商配置模型、额度统计 + **`oneboard-proxy` 独立进程** | WPF 供应商与官方账号管理面板，按需拉起/关闭代理引擎 | `lazy` + `isolatedProcess` |
| **`text-tools`** | **`oneboard-text-core`**（JSON/JWT/时间戳/编解码/密码/AI 模板） | WPF 紧凑工具面板，零重复实现算法 | `lazy` |
| **`network-capture`** | **`oneboard-capture` 纯 Rust 独立进程**（MITM/断点/Mock/HAR/cURL） | WinINet 系统代理租约切换 + 崩溃自动恢复守护 + 证书安全生命周期管理 | `isolatedProcess` |
| **`local-intelligence`** | 索引切分、混合检索排序、RAG 提示词编排 + **`oneboard-indexer`** | 独立进程 `llama.cpp` / ONNX Embedding / RapidOCR + DXGI 差量屏幕记忆 | `isolatedProcess` |
| **`gateway`** | 网络方案配置模型与探测策略 | `netsh` / Win32 `IPHelper` 网卡网关与 DNS 直切 | `lazy` |
| **`theme-studio`** | 主题 Token 校验与 `.obtheme.zip` 打包解包 | WPF `ResourceDictionary` 动态换肤 | `lazy` |

---

## 4. Apple Silicon (M 系芯片) 核心能力替代与安全生命周期

### 4.1 本地 AI、嵌入与 OCR 独立引擎方案

| 能力领域 | macOS 实现 | Windows 独立引擎方案 | 生命周期与硬件降级策略 |
| :--- | :--- | :--- | :--- |
| **本地 LLM 推理** | `mlx-swift` + `mlx.metallib` | **独立子进程 `llama.cpp` (`llama-server`)** + GGUF 量化模型 | **按需启动，空闲超时退出归零**；硬件探测顺序：**CUDA** → **Vulkan** (AMD/Intel 核显与通用独显) → **AVX2/AVX-512 CPU**；自动发现本机 **Ollama / LM Studio** 免重复下载。模型与 GPU 后端严禁打入基础安装包。 |
| **本地语义嵌入** | `mlx-swift` / `NaturalLanguage` | **ONNX Runtime (DirectML / CPU)** 或 `llama.cpp` Embedding | 轻量模型 ~30–80MB，按需拉起批处理队列后空闲释放；写入统一 SQLite 向量索引。 |
| **离线高速 OCR** | Apple `Vision` | **主引擎：独立进程 RapidOCR (PaddleOCR v4 ONNX)**<br/>**零下载兜底：WinRT `Windows.Media.Ocr`** | 必须通过基准测试对比 720p/1080p/4K 与代码截图的精度与延迟（不未经实测预设结论）；截图数据经 **共享内存缓冲区** 传递，禁止字节数组多次深拷贝。 |
| **屏幕记忆** | `ScreenCaptureKit` + `Vision` | **DXGI / WGC 定时差量截帧** + 像素哈希去重 + RapidOCR + SQLite FTS5 | 受 `ResourceManager` 管控：静止画面跳过 OCR；CPU 低优先级限核；电池供电/低电量自动降频或暂停。 |

### 4.2 安全与证书生命周期管理（高风险能力红线）

1. **MITM 根证书安全管理（禁止仅靠裸跑 `certutil`）**：
   - 首次开启 HTTPS 抓包时弹出显式安全确认弹窗，说明信任范围与风险；
   - CA 私钥在 Windows 侧使用 **DPAPI (`ProtectedData` CurrentUser 作用域)** 加密存储（macOS 侧存于 Keychain），绝不裸存明文私钥；
   - 抓包进程绑定独立代理租约监护机制：无论主程序正常退出还是意外崩溃，自动恢复系统原代理配置；
   - 提供一键吊销/移除证书入口，并在卸载向导中默认清理已安装的本机 OneBoard CA 证书。
2. **代码签名防拦截**：鉴于项目采用 **GPL-3.0 开源协议**，Windows 1.0 发版前申请 **[SignPath Foundation](https://signpath.org/)** 开源免费代码签名证书集成至 GitHub Actions，消除 SmartScreen 蓝色警告与全局钩子误报。

---

## 5. 双端同步重构路线（Phase 0 → Phase 5）

摒弃“先移植功能再补性能债”的做法，严格按 **6 阶段门禁** 推进：

| 阶段 | 核心交付内容 | 硬验收门禁 |
| :--- | :--- | :--- |
| **Phase 0：性能基准与选型验证** | 搭建 `CoreRust/benches` (`Criterion`) 与 `OneBoardWin/benchmarks` (`BenchmarkDotNet`)；用最小原型实测 `.NET 10 LTS + WPF` 冷启动、空闲 Private Bytes、Per-Monitor V2 多屏 DPI 透明浮窗及 RapidOCR vs WinRT OCR 基准数据；冻结全部跨平台契约与 5 份规范文档 | 核心指标全部可自动采集并落盘基线；WPF 空载内存与多屏 DPI 表现通过验证（否则提前评估替代 UI 层） |
| **Phase 1：Rust 共享领域内核与 macOS 先行合流** | 完成 `oneboard-contracts`、`oneboard-text-core`、`oneboard-data-core`、`oneboard-sync-core`（含 WebDAV 增量同步/冲突解决/断点续传）与 `oneboard-ffi`；**macOS 端核心共享模块先行接入 `CoreRust` 验证** | Rust 核心单测与 `Criterion` 基准全绿；macOS 接入后 `swift test` 零回归且无性能回退 |
| **Phase 2：Runtime、三级插件 SDK 与 ResourceManager** | 实现跨平台统一 `ResourceManager`（6 大子系统）、统一 SQLite WAL 数据底座、统一 `EventBus` + 共享内存通道、扩展版 `manifest.json` 校验与三级插件运行时（`hot`/`lazy`/`isolatedProcess`）及权限守卫 | 空闲 30 分钟 CPU 趋近 0%、无界缓存/队列静态检查通过、独立进程空闲 TTL 回收 100% 内存验证通过 |
| **Phase 3：Windows 宿主与高频插件 MVP** | 完成 `OneBoardWin` 宿主微内核（托盘、热键、自动更新、Inno Setup + 便携版打包）与高频刚需插件：`clipboard`、`screenshot`、`launcher`、`file-staging`、`text-tools`、`ai-hub` | 宿主空载 30–50MB、高频工作态 60–100MB 达标；GitHub Actions `windows-latest` 全绿并产出 `Setup-x64/arm64.exe` |
| **Phase 4：独立重型引擎与全量插件齐备** | 交付纯 Rust 独立进程 `oneboard-capture`（双端同步移除 `mitmproxy`/Python）、独立进程 `llama.cpp`/Embedding/RapidOCR 与 `local-intelligence`、以及 `system-status`/`todo`/`calendar`/`gateway`/`theme-studio` | 抓包态内存 10–15MB 且退出归零；重型引擎按需启停无残留；插件市场 `catalog-windows.json` Ed25519 验签闭环打通 |
| **Phase 5：全量性能/内存回归、兼容性验收与正式发版** | 执行全套自动化 Benchmark 回归、100 次启停零内存泄漏测试、云端 Windows 11 x64/GPU 真机验收（CUDA/Vulkan、异构 DPI、Defender/SmartScreen、干净系统冷启动）与 SignPath 签名发布 | 全部性能与内存回归零超标；`releases-windows.json` 与 `catalog-windows.json` 正式上线，macOS 存量更新零影响 |

---

## 6. MacBook Air M3 单机开发与测试闭环

1. **日常开发与调试（本机 Win11 ARM64 虚拟机）**：
   - 使用 **VMware Fusion Pro（个人版免费）** 或 **Parallels Desktop** 运行 **Windows 11 ARM64**（内置 Prism 转译，可同时运行调试 `arm64` 原生与 `x64` 转译产物）。
   - **内存适配**：16GB/24GB M3 分给 VM 4 核 + 6–8GB 内存可直接跑 Rider/VS；8GB M3 在 macOS 侧编辑共享目录代码，VM 仅分 4GB 内存运行 `dotnet watch run` 与调试窗口，并将 `CARGO_TARGET_DIR`、`BaseOutputPath`、`BaseIntermediateOutputPath` 重定向至 VM 本地虚拟盘（如 `C:\build-cache\`）避免跨共享盘 IO 变慢。
2. **自动化构建与性能回归（GitHub Actions `windows-latest`）**：
   - 每次 Push/PR 在真实 x64 Windows Runner 上自动编译 `x86_64-pc-windows-msvc` 与 `aarch64-pc-windows-msvc` Rust 库、执行 `cargo test`、`dotnet test`、微基准回归检查并打包上传 `OneBoard-Setup-x64.exe`、`OneBoard-Setup-arm64.exe` 与便携版 `.zip`。
3. **发版前真机验收（按需租用云端 Windows 11 x64 / GPU 桌面）**：
   - 集中验收本机 ARM64 VM 无法覆盖的 4 项真机场景：**真实 NVIDIA CUDA / Vulkan 加速与显存回收**、**多屏异构 DPI (100% + 150%/175%) 截图与标注像素对齐**、**Windows Defender / SmartScreen 与全局钩子行为**、**无 `.NET SDK`/无 `VC++ Redist` 干净系统冷启动与卸载证书清理**。

[返回架构与技术](README.md)
