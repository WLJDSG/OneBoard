# OneBoard 跨平台重构与 Windows 端后续执行交接单（交接给 Antigravity）

> **仓库根目录**：`/Users/wenlanjun/办公/workspace/MyProject/OneBoard`  
> **当前分支**：`main`（所有 Phase 0→5 与深层补齐代码均在本地工作区未提交，**未经用户明确授权禁止执行 `git commit` / `git push`**）

---

## 一、开场必读与已冻结铁律（直接遵守，禁止推翻重议）

开干前先读 `AGENTS.md`（尤其是「跨平台复用与性能资源纪律」8 条铁律与目录 `README.md` 规范）。已冻结的底层决策摘要如下：

1. **技术栈**：macOS 维持 Swift（SwiftUI/AppKit）按阶段合流 `CoreRust`；Windows 为 **`.NET 10 LTS` + WPF + WPF-UI (`4.3.0`) + `H.NotifyIcon.Wpf` (`2.4.1`) + `Microsoft.Data.Sqlite`**，主力 **Windows 11（x64 & ARM64）**，Windows 10 22H2 仅作有限兼容。
2. **Rust 严格二分**：
   - `CoreRust/crates/`：进程内轻量共享内核（`oneboard-contracts` / `text-core` / `data-core` / `sync-core` / `ffi` via `csbindgen` + C Header）。
   - `CoreRust/engines/`：按需启停独立子进程（`oneboard-proxy`、`oneboard-capture` 纯 Rust 零 Python、`oneboard-indexer`）。
3. **三级插件运行时**：`hot`（关闭窗口即销毁 UI 树）、`lazy`（启动仅扫 `manifest.json` 零动态库加载）、`isolatedProcess`（独立子进程，停止/空闲超时即退出实现 OS 级 100% 物理内存归零）。
4. **Windows 严禁开发的模块与子功能**：
   - 整模块剔除：`mouse-scrolling`、`app-uninstaller`、`FinderSync`、`FolderPreviewExtension`、`Widgets`。
   - 子功能剔除：`launcher` 仅居中命令面板；`file-staging` 仅左/右边缘磁吸抽屉；`system-status` 不含 Apple 多设备电量；`todo`/`calendar` 不含 Apple 提醒事项/iCloud 同步。
5. **工程红线**：
   - 无界缓存/无界队列零容忍；单对象 >256 KB 严禁入内存缓存，必须落盘 `BlobStorage` 或走共享内存；MITM CA 私钥必须 DPAPI/Keychain 保护且支持一键吊销与卸载清理（`--cleanup-mitm-cert`）。
   - 严禁破坏 macOS 存量构建、`script/package_app.sh`、`releases.json`、`catalog.json`。
   - **每个新增自有目录（含子目录）必须补齐 `README.md`**，改动后必跑 `python3 script/check_docs.py`。

---

## 二、当前已完成状态（Phase 0 → Phase 5 + 补齐 + 首轮代码审查修复）

### 1. `CoreRust/`（本机已验证 `cargo test --workspace` 23/23 全绿）
- `crates/oneboard-contracts`：跨平台 v2 `manifest.json`、错误码、三级枚举、资源预算校验、FNV-1a 哈希。
- `crates/oneboard-text-core`：JSON 格式化/压缩、隐私脱敏、CSV/TSV/KV 洗表、模板单次渲染、JWT 解码。
- `crates/oneboard-data-core`：搜索评分、剪贴板 CRLF/LF 跨平台去重、有界 LRU+TTL 缓存。
- `crates/oneboard-sync-core`：WebDAV 三向增量同步计划、断点续传追踪、`.obbackup` v1（PBKDF2-HMAC-SHA256 + AES-256-GCM）。
- `crates/oneboard-ffi`：C-ABI 导出 + `include/oneboard_ffi.h` + `csbindgen`。
- `benches/`：`Criterion` 微基准。
- `engines/oneboard-proxy`：已从 `Plugins/com.oneboard.plugin.ai-hub/ProxyRuntime/` 迁入（注意：因依赖上游 git crate `cc-switch`，未放入顶层 offline workspace，需在联网终端或 CI 单独构建）。
- `engines/oneboard-capture`：纯 Rust HTTP/1.1 代理转发（含请求体透传与真实状态码解析）、CONNECT 隧道、`--mock-file` Mock 拦截、有界环形缓冲、支持 `--port` 与 `--listen host:port`、stdout 发出 `{"event":"ready"}` / `{"event":"entry"}`、stdin 响应 `{"action":"stop"}`。
- `engines/oneboard-indexer`：跨平台目录增量扫描独立子进程。

### 2. `OneBoardWin/`（代码与测试均已写完，待 Windows 真机/VM 首跑）
- `src/OneBoard.DesignSystem`：Fluent 紧凑主题令牌、`AcrylicFloatingWindow` 基类。
- `src/OneBoard.PluginSDK`：v2 清单契约、权限守卫、`PluginCatalogClient`（SHA-256 + Ed25519 验签）。
- `src/OneBoard.NativeBridge`：`CoreRust` P/Invoke 声明与 `try/finally` 自动释放封装。
- `src/OneBoard.Data`：SQLite WAL + FTS5 + `BlobStorage` + `MigrationManager`。
- `src/OneBoard.Runtime`：`ResourceManager` 6 子系统、`TieredPluginRuntime`、`DomainEventBus`、`NamedPipeIpcChannel`、`SharedMemoryLease`。
- `src/OneBoard.App`：
  - 宿主：`App.xaml(.cs)`（单实例锁、托盘、全局热键、关闭浮窗即销毁 UI 树、退出恢复代理与防 UI 线程死锁释放）、`HostBootstrap.cs`、`GlobalHotkeyService.cs`、`AutoUpdateService.cs`。
  - 全量 12 个模块服务 + 12 个 WPF 浮窗：`CommandPaletteWindow`、`ClipboardHistoryWindow`、`TransparentOverlayWindow`（含 `WindowsScreenCapturer.cs` Win32 GDI `BitBlt` 真实物理像素截屏 + DWM 帧等待）、`FileStagingDrawerWindow`、`TextToolsWindow`、`AiHubWindow`、`NetworkCaptureWindow`（含 `WinInetProxyConfigurator.cs` 注册表与 `InternetSetOption` 广播 + `SystemProxyLeaseGuard` 崩溃自愈）、`LocalIntelligenceWindow`（含 `HardwareAndModelManager.cs` CUDA/Vulkan/CPU 探测 + Ollama/LM Studio 端口探测 + SHA-256 按需模型目录）、`SystemStatusWindow`、`TodoCalendarWindow`、`GatewayWindow`、`ThemeStudioWindow`（实时冻结画刷切换主题令牌）。
- `benchmarks/OneBoard.Benchmarks`、`tests/OneBoard.Tests`（已补齐 `<UseWPF>true</UseWPF>`）、`installer/`（Inno Setup `OneBoard.iss` + `pack-portable.ps1`）、`scripts/`（`verify-memory-and-leak-gate.ps1` + `generate-windows-release-manifest.ps1`）。
- `.github/workflows/windows-ci.yml` 与 `windows-release.yml`。

### 3. `OneBoard/` 与 `Plugins/`（macOS 端合流，待本机终端跑完整 Xcode `swift test`）
- `OneBoard/Core/NativeBridge/CoreRustBridge.swift` + `OneBoard/Tests/Core/CoreRustBridgeTests.swift`。
- `OneBoard/Core/Resources/ResourceManager.swift`（6 子系统与 Windows 对齐）+ `OneBoard/Tests/Core/ResourceManagerTests.swift`，已接入 `OneBoard/Package.swift` 的 `OneBoardCore` target。
- `Plugins/com.oneboard.plugin.text-tools/Sources/TextToolsCoreRustBridge.swift`：`LocalTextTransformService` 与 `TextToolService` 优先调用 `CoreRust`，缺失 `liboneboard_ffi.dylib` 时自动回退至 Swift 存量实现。
- `Plugins/com.oneboard.plugin.network-capture/`：`build.sh` 支持随包打包并签名 `oneboard-capture`；`CaptureRuntime.swift` 在标准 `regular` 模式下优先启动纯 Rust `oneboard-capture`，保留 `mitmproxy` 兜底。

---

## 三、Antigravity 接手后的立即执行清单（按优先级顺序）

### Step 1：macOS 本机全量编译与回归验证（优先完成）
在 macOS 宿主终端执行（不要改动 `OneBoard/Package.swift` 的 `swiftLanguageModes: [.v5]`）：
```bash
cd /Users/wenlanjun/办公/workspace/MyProject/OneBoard
cargo build --release --manifest-path CoreRust/Cargo.toml -p oneboard-ffi -p oneboard-capture
nice -n 10 swift test --package-path OneBoard -j 4
bash Plugins/com.oneboard.plugin.text-tools/build.sh
bash Plugins/com.oneboard.plugin.network-capture/build.sh
```
- **验收目标**：`CoreRustBridgeTests`、`ResourceManagerTests` 与所有存量 macOS 测试全绿，两个插件 `.bundle` 编译签名通过；若出现 Swift 5 `StrictConcurrency` 警告或报错，当场修净。

### Step 2：Windows 11 ARM64 虚拟机 / CI 首轮编译与单测修绿
在用户的 Win11 ARM64 VM（或触发 GitHub Actions `windows-ci.yml`）执行：
```powershell
cd <仓库共享路径>\CoreRust
cargo build --release -p oneboard-ffi -p oneboard-capture -p oneboard-indexer
cd ..\OneBoardWin
dotnet build OneBoardWin.sln -c Release
dotnet test OneBoardWin.sln -c Release
```
- **验收目标**：修复首次在真实 Windows `.NET 10` SDK 上可能出现的任何 XAML 绑定、WPF-UI 4.3.0 控件命名空间、或 Win32 P/Invoke 细节编译问题，确保全部 xUnit 用例 100% 通过。

### Step 3：Windows 端实机体验与性能门禁验收
1. 运行 `.\scripts\verify-memory-and-leak-gate.ps1`，核对：
   - 冷启动耗时（目标 < 600ms）；
   - 空载内存 `PrivateMemorySize64` / `WorkingSet64`（目标 30–50MB）；
   - 反复开关 12 个浮窗后句柄数与内存无持续爬升。
2. 逐项走完 [Windows 端发版前真机验收清单](Windows端发版前真机验收清单.md) 中的 DPI 截图、系统代理启停/崩溃恢复、`--cleanup-mitm-cert` 卸载清理、以及 `oneboard-capture` / `oneboard-proxy` 停止即退出归零验证。

### Step 4：三个高价值深化优化项（实机跑通后按需推进）
1. **macOS `oneboard-capture` 流量明细 1:1 字段对齐**：将 `CoreRust/engines/oneboard-capture/src/main.rs` 的 `record_and_emit` 输出 JSON 对齐 `Plugins/com.oneboard.plugin.network-capture/Sources/CaptureModels.swift` 中的 `CaptureFlow` 结构，让 macOS 抓包表格直接渲染纯 Rust 引擎捕获的实时请求明细。
2. **Windows 多屏异构 DPI 截图拆分**：若在 100% + 200% 混合缩放双屏实测发现单 `TransparentOverlayWindow` 跨屏边缘有像素微偏，改为“每块物理显示器实例化一个独立 Overlay 窗口”并直接使用该屏原生 DPI 换算。
3. **`oneboard-capture` HTTPS MITM TLS 终结（可选增强）**：如需在 Windows 端对 HTTPS 密文做动态证书解包，在 `oneboard-capture` 引入 `rcgen` + `tokio-rustls`，通过共享内存或本地管道读取 `MitmCertificateManager` DPAPI 解密后的 CA 证书实现动态签发。

### Step 5：最终收口与发版准备
- 每次改动后务必执行 `python3 script/check_docs.py` 与 `cargo test --manifest-path CoreRust/Cargo.toml --workspace`。
- 在用户明确确认提交前，**不要执行 `git commit` / `git push`**，也不要主动重打 `build/OneBoard.dmg`。

[返回架构与技术目录](README.md)
