# OneBoard.Tests

OneBoard Windows 端 xUnit 单元测试与回归门禁工程。

## 文件

- `OneBoard.Tests.csproj`：xUnit 测试项目配置。
- `MetricsAndContractTests.cs`：空载内存预算边界、单实例锁、OCR CER/分位数计算与适配器可用性单元测试。
- `Phase2RuntimeAndDataTests.cs`：`ResourceManager` 有界缓存/背压/功耗/内存减压、SQLite WAL + FTS5 迁移与检索、`BlobStorage` 去重落盘、`TieredPluginRuntime` 三级生命周期与隔离红线、`SharedMemoryLease` 零拷贝读写单元测试。
- `Phase3HostAndPluginsTests.cs`：`HostBootstrap` 12 插件注册与剔除校验、剪贴板 CRLF/LF 去重与 256KB+ 落盘、Launcher 命令面板检索、文件暂存左右边缘磁吸归集、截图物理像素标注撤销栈、`AutoUpdateService` 架构更新判定单元测试。
- `Phase4EnginesAndPluginsTests.cs`：MITM DPAPI 证书保护与代理租约、本地智能 CUDA→Vulkan→CPU 降级与帧去重、系统状态与待办日历裁剪校验、网关防注入校验、`.obtheme.zip` 打包解包、`catalog-windows.json` Ed25519 验签闭环单元测试。
- `Phase5RegressionAndReleaseTests.cs`：100 次插件激活挂起零泄漏、100 次共享内存零句柄泄漏、50 次 SQLite WAL 写入检索零 `SQLITE_BUSY` 与 Windows/macOS 发版清单隔离契约测试。
