# Modules/TextTools

文本工具箱服务（`lazy` 级）。

## 文件

- `TextToolsService.cs`：将 JSON 格式化/压缩、隐私脱敏与 CSV/KV 转 Markdown 表格直接委托给 `CoreRust` 动态库，避免算法重复维护。
