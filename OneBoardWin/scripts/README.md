# OneBoardWin/scripts

Windows 端 Phase 5 自动化性能/内存门禁校验与发版清单生成脚本目录。

## 文件

- `verify-memory-and-leak-gate.ps1`：自动执行全量 xUnit 回归（含 100 次启停零泄漏）、采样宿主空载内存与冷启动基线并校核 50 MB / 1500 ms 门禁。
- `generate-windows-release-manifest.ps1`：为 `WLJDSG/OneBoard-Releases` 生成与 macOS 隔离的 `releases-windows.json` 与 `SHA256SUMS.txt`。
