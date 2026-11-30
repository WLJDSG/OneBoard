# FileStaging · Models

暂存文件记录及其数据库字段。

目录仅一个文件：[StagedFile.swift](StagedFile.swift) — 定义 `StagedFile`（自增 id、文件名、绝对路径、大小、安全域书签、PNG 缩略图、暂存时间）与 GRDB 表 `staged_files` 的列映射；`init(url:)` 校验普通文件并拒绝 `.app`，书签与缩略图由后续流程填充。
`staged_files` 表由 `FileStagingRepository` 负责读写。

[返回 FileStaging](../README.md) · [工程结构](../../README.md)
