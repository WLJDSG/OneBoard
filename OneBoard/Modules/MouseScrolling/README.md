# MouseScrolling · 鼠标滚动

配置普通鼠标滚轮的平滑、方向、最短步长、速度增益和收尾时间。

## 阅读入口

- [MouseScrollService.swift](MouseScrollService.swift)
- [MouseScrollConfiguration.swift](MouseScrollConfiguration.swift)

## 代码归属

以持续累积目标距离、逐帧追随的方式独立实现平滑滚轮。按真实帧间隔计算指数响应，同向输入不重置曲线，反向立即清空旧动量；起步在首个显示帧响应，不采用大比例即时跳动。保留整数像素余量与有限收尾时间。

辅助功能目标查询不阻塞物理输入。最新物理位置可信时继续输出，细微移动不排队；明显移动后的新刻度开启新目标，停止输入后的指针移动通过后台查询约束尾帧。触控板和合成事件旁路，不模拟触控板手势阶段，保留 session 路由和当前光标位置。

回归入口：`MouseScrollTests`，`script/check_mouse_scroll_async.py`、`check_mouse_scroll_nonblocking.py`，以及真实原生视图探针 `check_mouse_scroll_cadence.py` / `check_mouse_scroll_pointer.py` / `check_mouse_scroll_regions.py`。

[返回模块导航](../README.md) · [工程结构](../../README.md)

修改本模块前按需阅读[视觉与快捷键](../../../docs/工程约束/视觉与快捷键.md)。
