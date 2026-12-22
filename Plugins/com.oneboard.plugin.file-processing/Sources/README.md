# 文件处理源码

实现独立文件工作区和 macOS 原生处理能力。压缩包目录浏览与拖出界面复用 [ArchiveBrowser.swift](../../../OneBoard/FolderPreviewExtension/ArchiveBrowser.swift)，解压由插件引擎执行。

- [FileProcessingModel.swift](FileProcessingModel.swift) 插件入口、任务状态、批次与临时结果管理。
- [FileProcessingWindow.swift](FileProcessingWindow.swift) 文件选择、动态工具、拖放与结果保存。
- [FileToolPanels.swift](FileToolPanels.swift) 与样板间共用的文件工具面板和图标。
- [ProcessingOptionsView.swift](ProcessingOptionsView.swift) 归档选项、目录预览、命名预览及剪辑参数。
- [FileEngine.swift](FileEngine.swift) 受限工作进程、私有工作目录与文件副本。
- [StagedFileBatchProcessor.swift](StagedFileBatchProcessor.swift) 原有图片、影音、PDF 批处理。
- [MediaTools.swift](MediaTools.swift) WebP 编码、PDF 分页、视频导出与元数据清理。
