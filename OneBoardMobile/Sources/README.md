# 移动主控界面

本目录用 SwiftUI 和 UIKit 呈现 iPhone 与 iPad 会话。

- [OneBoardMobileApp.swift](OneBoardMobileApp.swift) 管理应用前后台、六位码、扫码自动定位、已配对设备及按需唤醒。
- [MobileWorkspace.swift](MobileWorkspace.swift) 按窗口尺寸排列画面、组合键栏、整块触控板和底栏，提供速启面板、固定键位与快捷搜索，支持横屏纯触控板，画面下方提供纯触控板、演示、暂存、打开应用和桌面操作等入口。
- [MobileSurface.swift](MobileSurface.swift) 绑定 Metal 视频渲染，画面直接点按、双击、长按拖动和双指缩放，触控板同时支持相对移动与双指滚动。双指轻点右键，三指或四指切换桌面、打开调度中心或应用窗口，四指捏合打开启动台、张开显示桌面，五指捏合显示应用菜单，系统优先接管时可用屏幕按钮。
- [MobileKeyboard.swift](MobileKeyboard.swift) 提供六排 Mac 键盘、锁定修饰键、发送受限键码组合、编辑和排序快捷键栏。
- [MobileTestEndpoints.swift](MobileTestEndpoints.swift) 在独立 UI 测试构建中提供两条回环连接和隔离的偏好设置。
- [MobileAttachments.swift](MobileAttachments.swift) 选择文档与照片，管理一次性照片暂存和发送入口。
