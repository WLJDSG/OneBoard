# MouseScrolling · 鼠标滚动

配置普通鼠标滚轮的平滑、方向、最短步长、速度增益和收尾时间。

设置由宿主管理，事件接收、显示帧和平滑投递运行在专用进程的主 RunLoop；不与抓包、截图或其他业务共享 UI 线程。运行进程复用签名主程序的 `--interaction-runtime scroll` 入口，不启动其他业务服务。参数通过管道发送快照，宿主退出关闭管道后停止滚轮接管。异常退出做有限重启；连续失败在鼠标设置显示状态。

## 阅读入口

- [MouseScrollService.swift](MouseScrollService.swift)
- [MouseScrollConfiguration.swift](MouseScrollConfiguration.swift)

## 构建边界

编译为独立 SwiftPM target `OneBoardMouseScrolling`，只依赖 `OneBoardCore` 与 `OneBoardDesignSystem`；交互进程状态、权限查询与应用装配经宿主闭包和 `OneBoardModuleHooks` 注入，不再直接引用 `BasicInteractionHost` 或 `PermissionManager`，避免与 `OneBoardKit` 形成双向依赖。

## 代码归属

以持续累积目标距离、逐帧追随的方式独立实现平滑滚轮。按真实帧间隔计算指数响应，同向输入不重置曲线，反向立即清空旧动量；起步在首个显示帧响应，不采用大比例即时跳动。保留整数像素余量与有限收尾时间。

辅助功能目标查询不阻塞物理输入。原生滚动区与 Web 主内容、导航、补充栏等语义面板分别识别；网页外壳不能把多个面板合成一个目标。后台缓存可见边界和窗口层叠，逐帧只做内存中的边界检查，活动期间后台定期刷新，不再同步枚举窗口或要求两次鼠标坐标完全相同。

点击通过系统鼠标按下计数取消旧动画及待处理输入，不扩大 event tap 或增加输入监控权限。合成帧在会话层实际分发前再次检查点击计数、会话起点和指针所属边界，拒绝排队期间失效的旧帧；自然收尾仍允许最后一帧完成。首次查询期间暂存移动后的真实刻度并按顺序路由，取消不会复活旧输入。未知目标保持保守检查。触控板和合成事件旁路，不模拟触控板手势阶段，保留 session 路由和当前光标位置。

回归入口：`MouseScrollTests`，`script/check_mouse_scroll_async.py`、`check_mouse_scroll_nonblocking.py`，以及真实原生视图探针 `check_mouse_scroll_cadence.py` / `check_mouse_scroll_pointer.py` / `check_mouse_scroll_regions.py`。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[视觉与快捷键](../../../docs/工程约束/视觉与快捷键.md)。
