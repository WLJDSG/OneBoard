# Shared · FileIntegration

处理 Finder 菜单与桌面上的新建文件、打开终端请求。

[FinderFileCreation.swift](FinderFileCreation.swift) 定义 `FinderFileKind`、菜单上下文与命令、`oneboard://new-file` 请求，以及按类型生成文本或 docx/xlsx 模板的 `FinderFileCreator`；[DesktopFileCreation.swift](DesktopFileCreation.swift) 优先用桌面目录的安全作用域书签创建文件，并在 Finder 中选中结果。这里只负责位置、权限与菜单请求，业务文件内容由调用方提供。

新建与终端请求经 `oneboard://` 交给主应用 `application(_:open:)`，创建失败时弹窗提示。

[返回 Shared](../README.md) · [工程结构](../../README.md)
