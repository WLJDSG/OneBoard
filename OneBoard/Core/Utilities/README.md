# Core · Utilities

提供跨模块复用的全局常量、缩略图、剪贴板类型映射与敏感操作验证。

[Constants.swift](Constants.swift) 定义轮询间隔、保留条数、窗口尺寸、数据库文件名及 UserDefaults 键；[AppLogger.swift](AppLogger.swift) 基于 `os.Logger` 按模块划分日志分类；[ProcessRunner.swift](ProcessRunner.swift) 统一执行外部子进程并提供管道排空与超时保护；[DiagnosticLogExporter.swift](DiagnosticLogExporter.swift) 导出近期 `com.oneboard.mac` 诊断日志到桌面；[FilePathSafety.swift](FilePathSafety.swift) 提供防符号链接路径校验；[FileIconProvider.swift](FileIconProvider.swift) 异步生成 QuickLook 缩略图并处理取消与回退；[PasteboardTypeMapper.swift](PasteboardTypeMapper.swift) 映射文本、RTF、HTML、图片和文件 URL；[SensitiveOperationAuthorizer.swift](SensitiveOperationAuthorizer.swift) 用 LocalAuthentication 校验设备所有者。这里放不持有业务状态的工具，权限流程归 Shared/Permissions。

新增常量先归入 `Constants` 的对应分组，避免魔法数字散落到各模块。

[返回 Core](../README.md) · [工程结构](../../README.md)
- [FeaturePlugin.swift](FeaturePlugin.swift) — 微内核功能插件契约（`OneBoardFeaturePlugin`、`FeaturePluginRegistry`）与领域事件总线（`DomainEventBus`）
- [ModuleContracts.swift](ModuleContracts.swift) — 跨模块轻量能力钩子（解耦独立业务 Target 与 AI 服务）
