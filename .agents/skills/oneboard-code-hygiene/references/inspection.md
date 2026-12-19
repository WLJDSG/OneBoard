# OneBoard 工程卫生与性能巡检 · 验收依据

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
   - 按 [开发流程](../../../../docs/开发与发布/开发流程.md#验证代码) 选择验证范围。公共逻辑、跨模块影响或定向异常需要扩大验证时说明原因。按仓库规则记录实际产品改动，纯巡检不写发布日志。
