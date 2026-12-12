# FileStaging · Services

文件拖拽检测、刘海区域状态与暂存记录持久化。

目录七个文件：[DragDetector.swift](DragDetector.swift) 轮询系统拖拽 pasteboard 判断是否为文件拖拽并发出通知，不监听键盘等输入事件；[DynamicIslandStateStore.swift](DynamicIslandStateStore.swift) 合并录音、媒体播放与空闲上下文，向刘海与番茄钟 pill 提供媒体快照和计时状态；[FileStagingRepository.swift](FileStagingRepository.swift) 通过 GRDB 对暂存文件做插入、查询与删除；[LanDropServer.swift](LanDropServer.swift) 基于 `Network.framework` 提供 5 分钟阅后即焚的局域网流式 HTTP 双向互传与内嵌 H5 服务；[LanDropServer+HTTP.swift](LanDropServer+HTTP.swift) 承载连接管理、HTTP 路由与流式收发；[LanDropServer+WebUI.swift](LanDropServer+WebUI.swift) 生成内嵌移动端单文件 H5 页面；[StagedFileBatchProcessor.swift](StagedFileBatchProcessor.swift) 提供后台 ZIP 打包、原生 ImageIO 图片压缩转格式（WebP/JPEG/PNG）及批量清除 EXIF 隐私元数据能力。
`DynamicIslandStateStore` 由 `@MainActor` 隔离，番茄钟预设与运行状态也从这里读取。

[返回 FileStaging](../README.md) · [工程结构](../../README.md)
