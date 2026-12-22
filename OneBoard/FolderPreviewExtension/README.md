# FolderPreviewExtension · 文件夹预览

独立沙盒 Quick Look 扩展。Finder 和桌面负责空格打开、关闭预览；扩展提供目录、格式化文档和压缩包预览，不依赖主应用运行。沙盒保留用户选择文件只读权限，拖出通过本地 com.apple.coredrag 与接收窗口通信。

- `ArchiveReader.h`、`ArchiveReader.swift`：系统 libarchive 接口与沙盒内 ZIP、7z、RAR、TAR 系列目录读取和按需导出，最多 10000 项，路径总计 2 MB，单次拖出最多 512 MiB。
- `ArchiveBrowser.swift`：与文件处理插件共用的目录导航、搜索结果和AppKit 文件 URL 拖出。
- `FolderContents.swift`：直接子项读取、排序、偏好、访问作用域、异步目录占用大小统计与可取消导航会话。
- `FormattedDocumentPreview.swift`：离线沙盒 `WKWebView` 格式化文档渲染器与「预览 / 源码」视图（支持 Markdown/JSON/YAML/TOML/XML/CSV/TSV/HTML/常见代码）。
- `PreviewViewController.swift`：AppKit 文件夹双栏视图与单文件格式化文档视图分流、路径导航和局部事件路由。
- `PreviewSupport.swift`：系统文件与格式化文档预览、缩略图队列、64 MB 缓存和扩展文案。

通过 `script/build_folder_preview.sh` 独立构建、嵌入并签名，不进入 OneBoardKit。扩展 ID 从宿主 ID 派生为 `.folder-preview`；偏好仅存扩展自己的 UserDefaults，文案随系统语言，不跨进程同步。

macOS 27 的扩展沙盒默认拒绝 QuickLookThumbnailing 服务连接。签名配置仅增加 `com.apple.quicklook.ThumbnailsAgent` 的 Mach 服务查找例外，继续保留只读文件作用域，不增加文件路径例外或键盘监听服务访问。服务不可用时仍回退系统文件图标。

运行 `python3 script/tests/test_folder_preview.py` 验证核心行为与配置。真正的空格开关、目录导航和媒体焦点行为必须在 Finder 中验收。

[返回工程结构](../README.md)

目录枚举与自然排序在后台任务执行，渲染仅重建当前可见的列表或网格；模式切换从会话恢复选择与滚动。扩展管理入口位于主应用“授权”页。

加载期间保留导航历史的选择和滚动位置；对当前目录的一次进入意图可等待当前读取完成，重复意图合并并随新请求、刷新或关闭取消。导航界面完成重建后恢复预览根视图键盘焦点。

进入子目录后选中当前排序的第一项并更新右侧预览；空目录不选择。首次打开 Finder 交付的根目录仍无选择，返回祖先恢复历史选择；刷新不重复强制选中首项。

根视图在 `performKeyEquivalent(with:)` 中处理 ⌘↑／⌘↓／⌘R，覆盖焦点位于子控件时的 AppKit 快捷键预处理；普通方向键沿用 `keyDown`。未处理的按键继续交给系统。`python3 script/tests/test_folder_key_equivalent.py` 使用离屏原生窗口验证该入口，真实 Finder 跨进程转发仍须单独验收。

预览出现时先向所属窗口请求 `makeKey()`，再设置根视图为 first responder；目录加载和导航渲染不重复请求窗口激活。`python3 script/tests/test_folder_activation.py` 验证 NSWindow／NSPanel 下的请求时序与取消边界，不替代 Finder 远程宿主的首次按键验收。
