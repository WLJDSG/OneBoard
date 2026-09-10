# 菜单栏管理

菜单栏管理完整使用 Thaw 2.0.1（`d5eab80b4e1f62328a8b130994220e49524a48d1`），要求 macOS 26、辅助功能与屏幕录制权限。默认关闭。

在 OneBoard 设置开启后，左键主图标展开上游 Thaw Bar，右键保留主菜单。设置中的「展开图标」可直接打开图标栏。「图标布局」「交互」「展开栏」显示上游布局与配置界面。

完整源码位于 `OneBoard/Modules/MenuBarOrganizer/Engine`，通过 Xcode 编译成同进程模块。上游的窗口枚举、XPC 应用识别、图像缓存、IceBar、移动与点击直接参与生产构建。`OneBoard/Modules/MenuBarOrganizer/MenuBarOrganizerHost.swift` 仅负责启停与界面桥接。旧自制实现已删除；现行构建仅使用上游引擎与宿主桥接。

首次接入保留第三方图标相对顺序、状态项 autosaveName 和旧偏好数据；无效的旧控制项布局先备份，再在状态项创建前采用上游主入口 0、分隔项 1 的初始化规则。Thaw 布局编辑后使用其自身持久化；不把旧算法的虚拟排序反复写回系统。

详细宿主改动与构建方式见 [集成说明](../../OneBoard/Modules/MenuBarOrganizer/Engine/ONEBOARD-INTEGRATION.md)。分发附 GPL-3.0、版权声明和完整对应源码包。
