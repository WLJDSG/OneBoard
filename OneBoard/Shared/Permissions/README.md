# Shared · Permissions

管理系统权限、目录授权和本机 AI 工具访问。

- [ToolAccessPage.swift](ToolAccessPage.swift) 展示连接开关、权限管理、撤权和最近活动。
- [ToolAccessPrompts.swift](ToolAccessPrompts.swift) 处理授权期限、单项工具、待办范围与写入预览。
- [ToolClientSettings.swift](ToolClientSettings.swift) 展示四款客户端的检测、配置、诊断、修复、移除与还原。

[PermissionManager.swift](PermissionManager.swift) 处理辅助功能、屏幕录制、通知、日历、提醒事项、完全磁盘访问与 Finder 扩展的检查、引导和重置；[PermissionTypes.swift](PermissionTypes.swift) 定义系统托管能力、权限种类与对应系统设置入口；[PermissionGuideWindow.swift](PermissionGuideWindow.swift) 是拖拽授权引导浮窗与系统设置跳转；[FolderAccessStore.swift](FolderAccessStore.swift) 管理桌面与 iCloud 的安全作用域书签；[SystemCapabilityViewModel.swift](SystemCapabilityViewModel.swift) 汇总权限、Helper 与登录项状态；[FolderPreviewAuthorizationRow.swift](FolderPreviewAuthorizationRow.swift) 是文件夹预览能力的设置行。授权记录只保存在本机。

启动只检查本地书签，不主动探测未授权的用户目录。

[返回 Shared](../README.md) · [工程结构](../../README.md)
