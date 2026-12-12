# Tests · FileStaging

文件暂存模块回归：拖动检测、顶部/刘海暂存窗口、Finder 拖放负载与缩略图队列。

## 文件
- [DragDetectorTests.swift](DragDetectorTests.swift) — 拖动检测不依赖文件访问权限；旧文件拖动不确认后续窗口拖动；类型过滤只接受文件 URL/普通文件；无可读 URL 不确认。
- [FileDropTargetTests.swift](FileDropTargetTests.swift) — 暂存窗展示期间不缩放；文件拖动打开并保持至释放；热点含刘海底区；刘海需持续半秒；拖出提供 Finder URL 与原生命中；拒绝纯文本；兼容旧文件名负载；顶部居中。
- [FileShelfDropSessionTests.swift](FileShelfDropSessionTests.swift) — 宿主目的地完成原生 drop 回调。
- [FileStagingThumbnailTests.swift](FileStagingThumbnailTests.swift) — 发布早于预览去重、迟到移除；后续成功不掩盖先前错误；队列并发/去重/取消；取消保留槽位；元数据先行与目录拒绝；QuickLook 不阻塞主线程；无效预览回退缓存图标。
- [LanDropServerTests.swift](LanDropServerTests.swift) — 局域网网卡/私网 IP 过滤、防路径穿越文件名净化与环回 HTTP 流式收发/Range/Token 鉴权测试。
- [StagedFileBatchProcessorTests.swift](StagedFileBatchProcessorTests.swift) — ZIP 打包、原生 ImageIO 图片转 WebP 压缩与批量清除 EXIF/GPS 隐私元数据测试。

[返回 Tests](../../README.md)
