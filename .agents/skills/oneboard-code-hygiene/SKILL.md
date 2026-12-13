---
name: oneboard-code-hygiene
description: OneBoard 迭代后的工程卫生、后台能耗、本地化完整性与规范巡检。用于阶段性重构、代码健康排查或发版前全面体检；普通单点功能开发不触发。
---

# OneBoard 工程卫生与性能巡检

对 OneBoard 仓库做系统性体检，尽早发现后台唤醒、主线程阻塞、本地化遗漏、日志散落、超大文件与测试覆盖盲区。

## 触发边界

- 适用：大功能合入后巡检、发版前全面体检、用户要求排查可优化点或重构整理。
- 不适用：常规单模块小修、纯文案调整或已有明确缺陷的真机交互回归（后者用 `oneboard-live-regression`）。

## 巡检清单

1. **文档与目录同步**
   - 从仓库根目录运行 `python3 script/check_docs.py`，确认新增/移动目录均有 `README.md` 且相对链接有效。
2. **本地化与占位符**
   - 运行 `python3 script/check_l10n.py`，确认 `English.swift` 无缺失词条且 `%@` 占位符数量完全匹配。
3. **后台能耗与主线程风险**
   - 检查新增 `Timer.scheduledTimer` 是否按需启停并设置了 `tolerance`。
   - 检查是否存在主线程同步磁盘 I/O 或 `Process().waitUntilExit()` 阻塞。
   - 检查高频循环（如每秒时钟）内是否重复创建 `DateFormatter` 或空跑外部脚本子进程。
4. **日志、安全、子进程与数据库**
   - 扫描 `OneBoard/{App,Core,Modules,Shared}` 是否有新增裸 `print()`，统一收敛至 `AppLogger`。
   - 核对外部子进程调用优先使用 `ProcessRunner`（带超时与管道异步排空），避免裸 `waitUntilExit()` 无限阻塞。
   - 核对数据库操作通过 `DatabaseManager.shared.queue`（`any DatabaseWriter` / WAL `DatabasePool`）执行，避免单连接阻塞。
5. **插件体系、安全与边界隔离**
   - 核对 `OneBoard/Resources/Info.plist` 中已配置 `OneBoardPluginMarketplacePublicKey`，且 `InstalledPluginStore` 默认官方目录不含硬编码示例插件。
   - 核对独立外部插件源码位于根目录 `Plugins/`，不混入 `OneBoard/Package.swift` 或主程序打包脚本；新增外部插件需校验 `manifest.json` 必填字段与最小权限声明。
6. **并发安全、代码规模与测试门禁**
   - 检查构建输出是否存在 `Invalid Exclude` 路径警告或 Swift 6 并发安全预警（如非隔离默认参数引用 `@MainActor` 单例、并发闭包捕获可变 `var`）。
   - 关注突破 1,000 行的视图或服务文件，按视图区块或 `extension` 同目录拆分并同步 `README.md`。
   - 核对 `OneBoard/Tests/Modules/` 是否覆盖全部功能模块，避免测试文件使用批次或日期前缀。
7. **验证与交付**
   - 按 `AGENTS.md` 约定使用 `nice -n 10 swift test --package-path OneBoard -j 4` 验证全绿（0 失败），更新 `CHANGELOG.md` 与 `docs/开发日志/`。
