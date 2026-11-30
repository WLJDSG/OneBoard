# CloudSync · ViewModels

同步开关、手动同步与恢复的页面状态协调。

目录仅一个文件：[CloudSyncViewModel.swift](CloudSyncViewModel.swift) — 维护同步开关、最近同步时间、备份目录显示与错误信息；观察 `UserDefaults` 变化防抖触发上传，轮询远端并在需要时应用恢复，同时避免把远端快照回写成新的上传。
重装恢复必须由用户明确触发，日常同步只记录时间与提示。

[返回 CloudSync](../README.md) · [工程结构](../../README.md)
