# MouseScrolling · 鼠标滚动

配置普通鼠标滚轮的平滑、方向、最短步长、速度增益和收尾时间。

设置由宿主管理，事件接收、显示帧和平滑投递运行在专用进程的主 RunLoop；不与抓包、截图或其他业务共享 UI 线程。运行进程复用签名主程序的 `--interaction-runtime scroll` 入口，不启动其他业务服务。参数通过管道发送快照，宿主退出关闭管道后停止滚轮接管。异常退出做有限重启；连续失败在鼠标设置显示状态。

## 阅读入口

- [MouseScrollService.swift](MouseScrollService.swift)
- [MouseScrollConfiguration.swift](MouseScrollConfiguration.swift)

## 代码归属

以持续累积目标距离、逐帧追随的方式独立实现平滑滚轮。按真实帧间隔计算指数响应，同向输入不重置曲线，反向立即清空旧动量；起步在首个显示帧响应，不采用大比例即时跳动。保留整数像素余量与有限收尾时间。

辅助功能目标查询不阻塞物理输入。最新物理位置可信时继续输出，细微移动不排队；明显移动后的新刻度开启新目标，停止输入后的指针移动通过后台查询约束尾帧。触控板和合成事件旁路，不模拟触控板手势阶段，保留 session 路由和当前光标位置。

回归入口：`MouseScrollTests`，`script/check_mouse_scroll_async.py`、`check_mouse_scroll_nonblocking.py`，以及真实原生视图探针 `check_mouse_scroll_cadence.py` / `check_mouse_scroll_pointer.py` / `check_mouse_scroll_regions.py`。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[视觉与快捷键](../../../docs/工程约束/视觉与快捷键.md)。
