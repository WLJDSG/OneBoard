# OneBoard 工程卫生与性能巡检 · 验收依据

## 巡检清单

1. **文档与本地化**
   - 按[检索与验证](../../../../AGENTS.md#检索与验证)执行文档和本地化检查。目录变更对照[目录与 README](../../../../AGENTS.md#目录与-readme)核实清单内容。
2. **后台能耗与主线程风险**
   - 对照[默认规则](../../../../AGENTS.md#默认规则)核查常驻计时器生命周期、主线程 I/O 和子进程等待。
   - 检查高频循环（如每秒时钟）内是否重复创建 `DateFormatter` 或空跑外部脚本子进程。
3. **日志、安全、子进程与数据库**
   - 按[默认规则](../../../../AGENTS.md#默认规则)扫描 `OneBoard/{App,Core,Modules,Shared}` 中的日志和外部进程调用，额外核对管道是否异步排空。
   - 核对数据库操作通过 `DatabaseManager.shared.queue`（`any DatabaseWriter` / WAL `DatabasePool`）执行，避免单连接阻塞。
4. **插件体系、安全与边界隔离**
   - 核对 `OneBoard/Resources/Info.plist` 中已配置 `OneBoardPluginMarketplacePublicKey`，且 `InstalledPluginStore` 默认官方目录不含硬编码示例插件。
   - 按[插件打包边界](../../../../AGENTS.md#git-远程与推送授权)核对 `OneBoard/Package.swift` 和主程序打包脚本。新增外部插件需校验 `manifest.json` 必填字段与最小权限声明。
5. **并发安全、代码规模与测试门禁**
   - 检查构建输出是否存在 `Invalid Exclude` 路径警告或 Swift 6 并发安全预警（如非隔离默认参数引用 `@MainActor` 单例、并发闭包捕获可变 `var`）。
   - 关注突破 1,000 行的视图或服务文件，按视图区块或 `extension` 同目录拆分并同步 `README.md`。
   - 核对 `OneBoard/Tests/Modules/` 是否覆盖全部功能模块，目录和命名遵循[测试组织](../../../../AGENTS.md#测试组织)。
6. **验证与交付**
   - 按 [开发流程](../../../../docs/开发与发布/开发流程.md#验证代码) 选择验证范围。公共逻辑、跨模块影响或定向异常需要扩大验证时说明原因。按仓库规则记录实际产品改动，纯巡检不写发布日志。
