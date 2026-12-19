# Shared · FileIntegration

处理 Finder 菜单与桌面上的新建文件、打开终端请求。

[FinderFileCreation.swift](FinderFileCreation.swift) 定义 `FinderFileKind`、菜单上下文与命令、`oneboard://new-file` 请求，以及按类型生成文本或 docx/xlsx 模板的 `FinderFileCreator`；[DesktopFileCreation.swift](DesktopFileCreation.swift) 优先用桌面目录的安全作用域书签创建文件，并在 Finder 中选中结果。这里只负责位置、权限与菜单请求，业务文件内容由调用方提供。

新建与终端请求经 `oneboard://` 交给主应用 `application(_:open:)`，创建失败时弹窗提示。

[返回 Shared](../README.md) · [工程结构](../../README.md)

[FinderMenuBuilder.swift](FinderMenuBuilder.swift) 为访达扩展和系统服务生成同一组可配置的命令与图标。

[ArchiveSelection.swift](ArchiveSelection.swift) 提供访达扩展与文件处理窗口共用的压缩包类型和多选菜单规则。FinderFileCreation.swift 中的 `FinderContextMenuSettings` 保存压缩、解压、预览三项偏好，快速 ZIP 和其他格式共用压缩开关。归档命令通过短时、单次票据交给宿主。
