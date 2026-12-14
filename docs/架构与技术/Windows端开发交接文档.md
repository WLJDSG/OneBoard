# OneBoard Windows 端开发交接文档

本文档面向接手推进跨平台重构与 Windows 端开发的工程师 / AI Agent，汇总**已冻结架构决策、五文档规范体系索引、现有可复用源码资产、工程红线以及 Phase 0 / Phase 1 立即开工清单**。接手后可直接按序推进，无需重复向用户确认架构方向。

---

## 1. 当前交接状态与五文档体系

- **当前状态**：跨平台底层架构已完成评审升级与架构冻结，**尚未开始编写 `CoreRust/`、`OneBoardWin/` 或 `.github/workflows/` 代码**。
- **开工前必读规范体系**：
  1. [Windows 端跨平台架构与实施方案](Windows端跨平台架构与实施方案.md) — 双端同源架构总纲、功能裁剪清单、Phase 0→5 路线与 M3 测试闭环。
  2. [跨平台性能与资源管理规范](跨平台性能与资源管理规范.md) — 四维性能指标、分状态内存预算、`ResourceManager` 六大子系统与统一 SQLite 数据底座。
  3. [跨平台插件 SDK 与通信协议](跨平台插件SDK与通信协议.md) — `manifest.json` 扩展字段、三级生命周期、五类通信通道、零拷贝共享内存与权限隔离矩阵。
  4. [跨平台性能基准与回归测试](跨平台性能基准与回归测试.md) — `Criterion` / `BenchmarkDotNet` / `dotnet-counters` / Instruments 工具链与 CI 回归门禁。
  5. 本文档 — 锁定决策速查、资产索引与 Phase 0→1 执行清单。

---

## 2. 已锁定决策速查（直接沿用，勿重复确认）

1. **推进路线**：**双端同步重构（Phase 0 → Phase 5）**。先建性能基准与 `CoreRust` 共享领域内核，让 macOS 存量核心逻辑先行接入验证，再开发 Windows 宿主与全量插件。
2. **技术栈与系统边界**：
   - macOS 保持 Swift 原生（SwiftUI/AppKit），按阶段接入 `CoreRust`。
   - Windows 采用 **`.NET 10 LTS` + WPF + WPF-UI（Fluent）**；以 **Windows 11 (x64 & ARM64)** 为主力验证平台，**Windows 10 22H2** 仅作有限兼容边界。
   - Rust 严格二分：**进程内轻量 `CoreRust/crates/`（Domain Core）** + **独立高负载子进程 `CoreRust/engines/`（Proxy、纯 Rust Capture、Indexer）**。
3. **抓包引擎路线**：**一步到位纯 Rust 独立进程 `oneboard-capture`**（基于 `hudsucker`/`hyper`/`rustls`），双端彻底移除 `mitmproxy`/Python 依赖；配套代理租约崩溃恢复与 DPAPI/Keychain 私钥保护。
4. **插件运行时模型**：**务实三级按需制**（`hot` / `lazy` / `isolatedProcess`）。启动仅读清单零动态库加载；普通 UI 插件关闭窗口即释放视图与缓存（不做易崩溃的进程内 UI DLL 强卸载）；重型引擎与高危插件强制独立子进程，空闲超时退出实现 OS 级 100% 物理内存归零。
5. **M 系能力替代**：本地推理 `llama.cpp`（CUDA → Vulkan → CPU + 本机 Ollama/LM Studio 自动发现）；语义嵌入 ONNX Runtime；离线 OCR 主引擎 RapidOCR (ONNX) + WinRT OCR 零下载兜底（Phase 0 须跑实测基准）；屏幕记忆 DXGI/WGC 差量截帧 + 像素哈希去重 + FTS5。
6. **仓库拓扑（保持 3 仓不增仓）**：
   - `WLJDSG/OneBoard`（Monorepo 源码）
   - `WLJDSG/OneBoard-Releases`（macOS 维持 `v*` + `releases.json`；Win 新增 `win-v*` + `releases-windows.json`）
   - `WLJDSG/OneBoard-Plugins`（macOS 维持 `catalog.json`；Win 新增 `catalog-windows.json`，共用 Ed25519 公私钥）
7. **安装包与同步**：Inno Setup (`.exe` 每用户免管理员安装 + 自动更新) + 绿色便携版 `.zip`（基础包 30–50MB）；`CoreRust` 实现跨端 WebDAV（增量同步、冲突解决、断点续传）与加密 `.obbackup`。
8. **明确不做的模块与子功能（严禁开发）**：
   - 整模块剔除：`mouse-scrolling`、`app-uninstaller`、`FinderSync`、`FolderPreviewExtension`、`Widgets`。
   - 子功能剔除：`launcher` 不做全屏启动台与四指捏合（仅留居中命令面板）；`file-staging` 不做顶部刘海灵动岛（改为左/右边缘磁吸抽屉）；`system-status` 不做 Apple 多设备电量；`todo`/`calendar` 不做 Apple 提醒事项/日历/iCloud 同步。

---

## 3. 现有可复用资产与工程红线

### 3.1 仓库现有资产定位

| 资产路径 | 现状与交接用途 |
| :--- | :--- |
| [Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/](../../Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/README.md) | 现有 `oneboard-ai-proxy` Rust Cargo 工程；Phase 1 需迁入 `CoreRust/engines/oneboard-proxy` 并供双端统一调用 |
| [OneBoard/Core/Plugins/PluginManifest.swift](../../OneBoard/Core/Plugins/PluginManifest.swift) | 现有 v2 插件清单与 13 项权限风险分级、前向兼容解码实现；跨平台扩展 `tier`/`resourceBudget`/`platforms` 必须 100% 兼容此文件 |
| [OneBoard/Core/Plugins/DomainEventBus.swift](../../OneBoard/Core/Plugins/DomainEventBus.swift) | macOS 现有领域事件总线原型；作为跨平台统一 `EventBus` 事件命名的对齐参考 |
| [OneBoard/Core/Database/](../../OneBoard/Core/Database/README.md) | macOS 现有单队列 SQLite 迁移与密钥存储机制；与 Windows `OneBoard.Data` 共享 WAL/单写队列理念 |
| [Plugins/com.oneboard.plugin.network-capture/Runtime/CaptureProxyGuardian.swift](../../Plugins/com.oneboard.plugin.network-capture/Runtime/CaptureProxyGuardian.swift) | 现有系统代理租约与崩溃恢复守护设计；Phase 4 实现跨平台纯 Rust 抓包与 Windows 代理恢复时直接沿用其租约语义 |
| [script/release_github.sh](../../script/release_github.sh) & [script/release_plugins.sh](../../script/release_plugins.sh) | 现有 `releases.json` / `catalog.json` 生成与 Ed25519 签名脚本，保持对存量 macOS 客户端零破坏 |

### 3.2 不可触碰的工程红线

- 严格遵守 [AGENTS.md](../../AGENTS.md) 中的全部约定，特别是新增的 **「跨平台复用与性能资源纪律」**（8 条铁律）。
- 每个新增自有目录（含子目录）必须同步创建 `README.md`，调整文档后必须运行 `python3 script/check_docs.py`。
- **零破坏 macOS 存量**：不得改动 `OneBoard-Releases` 的 `releases.json` 或 `OneBoard-Plugins` 的 `catalog.json` 既有协议；不得破坏现有 macOS 打包脚本 `script/package_app.sh`。
- **安全与权限底线**：不得将高权限或非官方插件直接当作宿主内普通 DLL 信任；MITM CA 私钥必须受 DPAPI/Keychain 保护且卸载自动清理。

---

## 4. Phase 0 与 Phase 1 立即开工清单

### 4.1 Phase 0：性能基准、选型验证与骨架搭建（先测量，再编码）

1. **建立 Rust 基准骨架**：创建 `CoreRust/Cargo.toml` 与 `CoreRust/benches/`，引入 `Criterion`，搭建首个基准样例并跑通 `cargo bench`。
2. **建立 Windows `.NET 10 LTS` 验证原型与基准骨架**：
   - 创建 `OneBoardWin/OneBoardWin.sln`、`OneBoardWin/benchmarks/`（引入 `BenchmarkDotNet`）与最小 WPF 托盘+透明浮窗验证原型。
   - **选型硬核验收（决定 WPF 是否继续沿用）**：在 Win11 环境下实测最小 WPF 宿主（含托盘、Per-Monitor V2 透明全屏浮窗、无边框紧凑面板）的**冷启动 P50/P95、空载 Private Bytes、多屏异构 DPI (100%+150%) 坐标对齐**，记录入基线报告；若空载内存或透明层性能不达标，立即在 Phase 0 暂停并重评 UI 渲染方案。
3. **RapidOCR vs WinRT OCR 实测对比**：在标准截图样本集（720p/1080p/4K 中文、英文、代码截图）上采集耗时与字符准确率基线，正式确定默认 OCR 引擎参数。
4. **配置 CI 骨架**：新增 `.github/workflows/windows-ci.yml`，在 `windows-latest` 上跑通 `.NET 10 LTS` + Rust (`x86_64-pc-windows-msvc` & `aarch64-pc-windows-msvc`) 编译与测试。

### 4.2 Phase 1：共享领域内核与 macOS 先行合流

1. 实现 `oneboard-contracts`、`oneboard-text-core`、`oneboard-data-core`、`oneboard-sync-core`（含 WebDAV 增量同步、冲突解决、断点续传、加密 `.obbackup`）及 `oneboard-ffi`（`csbindgen` 自动生成 C# 绑定 + C Header 供 Swift 桥接）。
2. 将 `Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/` 平滑迁入 `CoreRust/engines/oneboard-proxy`，保持 macOS 构建兼容。
3. **macOS 先行合流**：选取 `text-tools` 算法与配置同步模块优先切换调用 `CoreRust`，验证 FFI 稳定性、零内存泄漏与 `swift test` 全绿后，再进入 Phase 2（`ResourceManager` + 三级插件运行时）。

---

## 5. MacBook Air M3 本地联调前置准备

开工 Phase 0 前，开发者需在 M3 MacBook Air 上完成以下本地环境准备：

1. 安装 **VMware Fusion Pro（个人版免费）** 或 **Parallels Desktop**，部署 **Windows 11 ARM64** 虚拟机。
2. 虚拟机内安装：`.NET 10 LTS SDK (ARM64 + x64)`、`Rustup`（安装 `aarch64-pc-windows-msvc` 与 `x86_64-pc-windows-msvc` target）、Visual Studio Build Tools（C++ 桌面开发负载）与 Inno Setup 6。
3. **内存与磁盘优化**：
   - 16GB/24GB M3：分给 VM 4 核 + 6–8GB 内存；
   - 8GB M3：在 macOS 侧编辑共享目录源码，VM 仅分 4GB 内存跑终端/调试窗口；
   - 无论内存大小，均在 VM 环境变量中将 `CARGO_TARGET_DIR`、`DOTNET` 的 `BaseOutputPath`/`BaseIntermediateOutputPath` 指向 VM 本地盘（如 `C:\build-cache\`），避免跨共享文件夹编译卡顿。

---

## 6. 阶段验收门禁（Phase 0 退出标准）

进入 Phase 1 编码前，以下 4 项必须全部打勾：

1. `python3 script/check_docs.py` 全绿，五份规范文档与 `AGENTS.md` 同步冻结。
2. `cargo bench --manifest-path CoreRust/Cargo.toml` 与 `dotnet run -c Release --project OneBoardWin/benchmarks` 可产出结构化基线 JSON。
3. `.NET 10 LTS + WPF` 原型完成冷启动、空载 Private Bytes（30–50MB 预算校验）与多屏异构 DPI 实测并归档报告。
4. GitHub Actions `windows-ci.yml` 在 `windows-latest` 跑通双架构 Rust + `.NET 10` 构建与单测。

[返回架构与技术](README.md)
