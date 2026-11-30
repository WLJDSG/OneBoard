# OneBoard 文档导航

项目用法见[根 README](../README.md)，全局工作规则维护在 [AGENTS.md](../AGENTS.md)，功能细节按需读取[工程约束](工程约束/README.md)。历史方案和验收记录用于追溯，不代表当前实现或当前版本已通过验收。

## 当前文档

[工程结构与模块职责](../OneBoard/README.md) · [功能模块导航](../OneBoard/Modules/README.md)

| 入口 | 内容 |
| --- | --- |
| [使用指南](使用指南/README.md) | 详细功能与权限说明 |
| [工程约束](工程约束/README.md) | 按任务读取的功能不变量 |
| [需求文档](需求文档/README.md) | 功能范围与业务要求 |
| [技术规范](技术规范/README.md) | 架构、模块和技术边界 |
| [设计规范](设计规范/README.md) | 界面与交互要求 |
| [开发步骤](开发步骤/README.md) | 实施与验证流程 |
| [打包与修复流程](打包与修复流程/README.md) | 构建、安装包与诊断 |
| [菜单栏管理](菜单栏管理/README.md) | Thaw 集成和使用说明 |
| [文本与开发工具](文本与开发工具/README.md) | 工具能力及协议范围 |
| [开发日志](开发日志/README.md) | 按月保存的变更、验收和截图 |

## 资料与历史方案

`修复记录/` 保存专题调查，`ui-mockups/` 保存界面草图。已被现行规范替代的早期设计、实施计划和旧菜单栏实现已清理，需要追溯时查看 Git 历史。

## 仓库目录职责

| 路径 | 职责 |
| --- | --- |
| `OneBoard/` | SwiftPM 工程、应用模块、资源和测试 |
| `OneBoard/Modules/MenuBarOrganizer/Engine/` | 菜单栏引擎源码、资源、服务及独立构建工程 |
| `OneBoard/Modules/AIModels/ProxyRuntime/` | Rust 代理及锁定依赖 |
| `script/` | 构建、打包、诊断、卸载与验证入口 |
| `docs/` | 产品、开发、专题资料与日志 |
| `.agents/` | 随仓库维护的 agent 技能（SKILL.md、执行配置与参考资料） |
| `.planning/` | 历史任务计划与进度记录，不代表当前实现 |
| `build/` | 仅保存最终 OneBoard.dmg，不提交版本库 |

## 维护方式

- 新文档优先放入已有专题，新增专题时补充本页导航。
- 日志保存为 `开发日志/YYYY-MM/YYYY-MM-DD.md` 或 `YYYY-MM-DD-主题.md`；截图放在同月份下对应主题目录，并使用相对链接。
- README 描述当前用法，AGENTS.md 维护精简全局规则，工程约束目录维护专题细节，日志保存历史证据；CLAUDE.md 只引用统一入口。
- 调整文件位置时同步相对链接和脚本引用。SwiftPM、菜单栏引擎、许可声明和发布脚本路径涉及构建契约，不为外观整齐随意重命名。

打包在 `.build-work/` 工作；镜像校验成功后清理临时发布产物。该目录及 SwiftPM/Cargo 编译缓存保留用于增量构建，`build/` 只保留 `OneBoard.dmg`。
