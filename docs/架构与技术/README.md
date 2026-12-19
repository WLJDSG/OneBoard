# 架构与技术

按“系统架构 → 协议与工具 → 视觉与开源参考”归类核心技术文档；具体功能底线见 [工程约束](../工程约束/README.md)，构建与发版见 [开发与发布](../开发与发布/README.md)。

## 1. 系统架构与插件体系

- **模块化目标拆分**：主工程采用 `App_minimal` 极简入口 + `OneBoardCore` / `OneBoardPersistence` / `OneBoardDesignSystem` 底层基础库 + 独立业务库 + `OneBoardKit` 宿主的解耦结构，详见 [OneBoard 工程结构](../../OneBoard/README.md)。
- **微内核与双轨插件运行时**：内置能力与外部插件经由 `OneBoardCore` 中的插件协议、事件总线与权限控制统一接入，详见 [Core/Plugins 模块说明](../../OneBoard/Core/Plugins/README.md)。
- **统一仓库开发、分仓库发版**：
  - 官方外部插件源码统一维护在仓库根 [Plugins/](../../Plugins/README.md)，与 `OneBoard/` 本体物理隔离；发布 App 不编译插件，发布插件不重编本体。
  - 官方插件市场托管在独立公开仓库 `WLJDSG/OneBoard-Plugins`（GitHub Releases），客户端默认拉取其 `catalog.json` 并用 Ed25519 公钥验签；增量发布流程见 [打包与发布流程](../开发与发布/打包与发布流程.md)。
  - 早期微内核与插件体系演进设计归档于 [下一代智能与效率能力演进方案](../归档/方案设计/下一代智能与效率能力演进方案.md)。

### 跨平台与 Windows 架构规范体系

| 文档 | 内容 |
| --- | --- |
| [Windows 端跨平台架构与实施方案](Windows端跨平台架构与实施方案.md) | 双端同源架构总纲、`.NET 10` + Rust 分层、功能裁剪清单、M 系替代与 M3 测试闭环 |
| [跨平台性能与资源管理规范](跨平台性能与资源管理规范.md) | 四维性能指标、分状态内存预算、`ResourceManager` 六大子系统与统一 SQLite 数据底座 |
| [跨平台插件 SDK 与通信协议](跨平台插件SDK与通信协议.md) | 插件分层目录复用、`manifest.json` 扩展、三级按需生命周期、共享内存与权限隔离 |
| [跨平台性能基准与回归测试](跨平台性能基准与回归测试.md) | `Criterion` / `BenchmarkDotNet` / `dotnet-counters` / Instruments 工具链与 CI 回归门禁 |
| [Windows 端开发交接文档](Windows端开发交接文档.md) | 锁定决策速查、可复用资产路径、工程红线与 Phase 0→1 立即开工清单 |
| [Windows 端发版前真机验收清单](Windows端发版前真机验收清单.md) | Phase 5 自动化内存门禁、云端 x64/GPU 四大真机验收场景与三仓发版零破坏核对 |
| [跨平台重构与 Windows 端后续执行交接单](跨平台重构与Windows端后续执行交接单.md) | 交接给 Antigravity 的当前进度快照、已完成模块与 Step 1→5 实机编译验收清单 |

### 远程桌面（规划）

[远程桌面实现方案](远程桌面方案.md)包含多端原型、原生键鼠、插件与共享内核分工、跨网直连、个人 Cloudflare 授权与自动中继、账户用量保护、分阶段验收和回退方案。

## 2. 协议、算法与外部接入

| 文档 | 内容 |
| --- | --- |
| [文本与开发工具](文本与开发工具.md) | 收藏与变量模板、AI 文本处理、JSON/时间戳/IP 及静态链接 OpenSSL/CryptoKit 密码算法规格 |
| [插件与主题开发指南](插件与主题开发指南.md) | 声明式 `theme.json` 主题包、JS 插件 `settingsPages` 表单与原生 `.bundle` 主题桥接开发指南 |
| [Codex 登录账号接入方案](Codex登录账号接入方案.md) | Codex 官方 App Server 协议边界、账号/工作区隔离与额度归属说明 |

## 3. UI 组件库与开源实现参考

| 文档 | 内容 |
| --- | --- |
| [UI 图标与组件库](UI图标与组件库.md) | 开源图标库与组件库检索清单（`AGENTS.md` UI 设计优先查库依据） |
| [截图开源参考](截图开源参考.md) | 截图捕获、窗口吸附、标注与长截图实现的开源对比参考 |
| [鼠标滚动开源参考](鼠标滚动开源参考.md) | Mos 风格平滑滚动、DisplayLink 刷新、指针隔离与真实视口回归参考 |

[返回文档导航](../README.md)
