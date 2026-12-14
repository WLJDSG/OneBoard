# OneBoardWin

OneBoard Windows 客户端（`.NET 10 LTS` + WPF + WPF-UI Fluent）解决方案根目录，面向 Windows 11（x64 & ARM64）主力平台并兼容 Windows 10 22H2。

## 目录与文件

- `OneBoardWin.sln`：Visual Studio / `dotnet` 解决方案入口。
- `Directory.Build.props`：共享编译配置与 `ONEBOARD_BUILD_CACHE` 虚拟机本地盘构建缓存重定向开关。
- `src/`：Windows 宿主、紧凑设计体系、统一数据底座、运行时与全量 12 个通用插件源码。
- `benchmarks/`：`BenchmarkDotNet` 微基准与 RapidOCR vs WinRT OCR 对比基准工程。
- `tests/`：xUnit 全量单元测试与 Phase 5 零泄漏回归测试工程。
- `installer/`：Inno Setup 每用户免管理员安装脚本与绿色便携版打包脚本。
- `scripts/`：Phase 5 自动化性能/内存门禁校验与 `releases-windows.json` 发版清单生成脚本。
