# OneBoard.Benchmarks/Ocr

Phase 0 离线 OCR 选型对比适配器与指标统计模块。

## 文件

- `OcrBenchmarkContracts.cs`：OCR 适配器接口、样本加载、Levenshtein CER、P50/P95 耗时与 JSON 报告输出。
- `WinRtOcrAdapter.cs`：Windows 原生零下载 `Windows.Media.Ocr` 兜底引擎适配器。
- `RapidOcrProcessAdapter.cs`：独立子进程 RapidOCR（PaddleOCR v4 ONNX）适配器与峰值内存采集骨架。
