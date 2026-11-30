# Todo · WindowManagement

管理待办浮动面板的顶部触发区、快捷键切换、固定与自动收起。

[TodoSlidePanelWindowManager.swift](TodoSlidePanelWindowManager.swift) 维护触发面板、`NSPanel` 宿主视图、屏幕定位和收起计时器；编辑、搜索或固定时抑制自动收起。窗口创建与生命周期集中在此，视图不自行开窗；`panelSize` 与 `pinned` 状态供面板视图读取。

收起延迟读取设置项 `todoAutoRetractDelay`，默认 1 秒；`suppressRetract` 可在拖放等操作后临时延后收起。

[返回 Todo](../README.md) · [工程结构](../../../README.md)
