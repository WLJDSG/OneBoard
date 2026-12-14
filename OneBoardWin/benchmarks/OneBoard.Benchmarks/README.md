# OneBoard.Benchmarks

Windows 端 `.NET 10` 性能基准工程，负责产出 `BenchmarkDotNet` JSON 基线与 Phase 0 离线 OCR 选型对比报告。

## 目录与文件

- `OneBoard.Benchmarks.csproj`：基准测试项目文件（引入 `BenchmarkDotNet`）。
- `Program.cs`：命令行入口，支持默认 `BenchmarkDotNet` 运行及 `--ocr-compare` OCR 实测对比模式。
- `Benchmarks/`：`BenchmarkDotNet` 微基准测试套件。
- `Ocr/`：WinRT OCR 与独立子进程 RapidOCR 对比适配器及 CER/P50/P95 指标计算器。
