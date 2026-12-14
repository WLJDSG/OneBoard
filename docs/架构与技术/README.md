# 架构与技术

按“系统架构 → 协议与工具 → 视觉与开源参考”归类核心技术文档；具体功能底线见 [工程约束](../工程约束/README.md)，构建与发版见 [开发与发布](../开发与发布/README.md)。

## 1. 系统架构与插件体系

- **模块化目标拆分**：主工程采用 `App_minimal` 极简入口 + `OneBoardCore` / `OneBoardPersistence` / `OneBoardDesignSystem` 底层基础库 + 独立业务库 + `OneBoardKit` 宿主的解耦结构，详见 [OneBoard 工程结构](../../OneBoard/README.md)。
- **微内核与双轨插件运行时**：内置能力与外部插件经由 `OneBoardCore` 中的插件协议、事件总线与权限控制统一接入，详见 [Core/Plugins 模块说明](../../OneBoard/Core/Plugins/README.md)。
- **统一仓库开发、分仓库发版**：
  - 官方外部插件源码统一维护在仓库根 [Plugins/](../../Plugins/README.md)，与 `OneBoard/` 本体物理隔离；发布 App 不编译插件，发布插件不重编本体。
  - 官方插件市场托管在独立公开仓库 `WLJDSG/OneBoard-Plugins`（GitHub Releases），客户端默认拉取其 `catalog.json` 并用 Ed25519 公钥验签；增量发布流程见 [打包与发布流程](../开发与发布/打包与发布流程.md)。
  - 早期微内核与插件体系演进设计归档于 [下一代智能与效率能力演进方案](../归档/方案设计/下一代智能与效率能力演进方案.md)。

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
