# Mac 主控与共享

本目录提供 Mac 设备首页、连接与授权流程、出门前自检和原生远程桌面窗口。

- [OneBoardRemote.swift](OneBoardRemote.swift) 管理窗口、菜单栏状态、退出及登录恢复。
- [RemoteHome.swift](RemoteHome.swift) 管理本机状态、远程访问开关、我的设备、共享栏和页面导航。
- [RemoteAddDevice.swift](RemoteAddDevice.swift) 显示本机邀请二维码和六位码，或在「附近的 Mac」中按标识选机连接。
- [RemoteConnections.swift](RemoteConnections.swift) 处理单次连接、保存并信任、旧版配对请求、授权回执、桌面授权升级和断开连接。
- [RemoteAccess.swift](RemoteAccess.swift) 编辑设备权限和有效期，按已有授权开启或结束限时外出待机。
- [RemotePreferences.swift](RemotePreferences.swift) 提供可信设备、连接记录、高级设置、按需唤醒和忘记设备入口。
- [RemoteStyle.swift](RemoteStyle.swift) 提供窗口配色、卡片、列表行和导航按钮。
- [RemoteDeviceArt.swift](RemoteDeviceArt.swift) 按设备类型组合系统外形图标和屏幕插画。
- [RemoteLandscape.swift](RemoteLandscape.swift) 为设备插画绘制山湖背景。
- [NativeDesktop.swift](NativeDesktop.swift) 以 Metal 显示远程画面，接收焦点范围内的原生键鼠事件，并在控制期间提供已安装应用菜单及切换确认。
- [DepartureCheck.swift](DepartureCheck.swift) 汇总权限、电源和显示器待处理项，提供精简的同网与跨网试连引导、锁屏说明及各项状态明细。
- [ScreenSharingGuide.swift](ScreenSharingGuide.swift) 提供系统共享设置入口，在另一台 Mac 上把合规的本地主机名交给 Apple 屏幕共享。
