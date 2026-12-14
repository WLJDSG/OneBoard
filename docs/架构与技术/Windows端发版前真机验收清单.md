# OneBoard Windows 端发版前真机验收清单（Phase 5）

本清单用于指导在 **云端 Windows 11 x64 / GPU 真机桌面** 与 **本机 M3 Win11 ARM64 虚拟机** 上完成正式发版前（`win-v*`）的最终门禁验收，确保零破坏存量 macOS 用户且所有性能、安全与兼容性底线全部达标。

---

## 1. 自动化性能与零泄漏门禁（必过）

在 Windows 终端仓库根目录执行：

```powershell
pwsh -File OneBoardWin\scripts\verify-memory-and-leak-gate.ps1
```

验收标准：
- 全量 xUnit 测试（Phase 0 / 2 / 3 / 4 / 5，含 100 次插件激活挂起循环、100 次 `SharedMemoryLease` 读写与 50 次 SQLite WAL 并发写入）**100% 通过**。
- 宿主冷启动时间 `managedStartupMs <= 1500 ms`。
- 宿主空载私有内存 `privateMemoryMb <= 50 MB`（目标 30–50 MB）；打开并关闭全部 6 个高频浮窗后，内存回落至基线附近且无持续爬升。
- `CoreRust` 微基准与全量单测全绿：`cargo test --manifest-path CoreRust/Cargo.toml --workspace` 与 `cargo bench --manifest-path CoreRust/Cargo.toml -- --test`。

---

## 2. 云端 Windows 11 x64 / GPU 真机专项验收（4 大场景）

| 验收场景 | 操作步骤 | 硬通过标准 |
| :--- | :--- | :--- |
| **1. NVIDIA CUDA / Vulkan 加速与显存归零** | 启动 `LocalIntelligence` 拉起本地 `llama-server` 执行一次推理，观察 `nvidia-smi` / 任务管理器 GPU 显存，随后停止引擎或等待空闲 TTL 超时 | 自动命中 CUDA（无 NVIDIA 卡时降级 Vulkan，最后 CPU）；退出后子进程消失且 **GPU 显存与物理内存 100% 归零** |
| **2. 多屏异构 DPI 截图与标注对齐** | 在 100% + 150%/175% 双屏环境下按 `Alt+A` 拉起透明浮窗，跨屏框选与保存 | 浮窗无错位、无截断、无模糊；物理像素坐标与实际截出区域 1:1 对齐；关闭浮窗后无句柄/位图残留 |
| **3. Defender / SmartScreen 与全局钩子** | 下载 GitHub Actions 产出的 SignPath 签名版 `OneBoard-Setup-x64-*.exe` 安装并运行，测试 `Alt+Space` / `Alt+V` / `Alt+A` 及剪贴板监听 | SmartScreen 无未知发布者蓝屏拦截；Defender 零误报；全局热键与 `AddClipboardFormatListener` 0 轮询稳定响应 |
| **4. 干净系统冷启动与卸载证书清理** | 在未安装 `.NET SDK` 与 `VC++ Redist` 的干净 Win11 系统安装运行，开启并关闭抓包引擎，再通过系统「应用与功能」卸载 OneBoard | 免管理员每用户安装成功；抓包态 `oneboard-capture.exe` 内存 10–15 MB 且停止即退；卸载后 `CurrentUser\Root` 中无 `OneBoard Local MITM Root CA`，`proxy-lease.json` 已清理且系统代理恢复原状 |

---

## 3. 三仓库发版零破坏核对

- `WLJDSG/OneBoard-Releases`：仅新增 `win-v*` Tag 与 `releases-windows.json`，**严禁修改** macOS 存量 `v*` 与 `releases.json`。
- `WLJDSG/OneBoard-Plugins`：仅新增 `catalog-windows.json` 与 `*.obplugin-win-*.zip`，共用既有 Ed25519 公私钥，**严禁修改** macOS 存量 `catalog.json`。
- 基础安装包体积核对：`OneBoard-Setup-x64-*.exe` / `OneBoard-Setup-arm64-*.exe` 保持在 **30–50 MB** 区间（不含本地大模型与重型 GPU 运行时）。

[返回架构与技术](README.md)
