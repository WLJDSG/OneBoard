# Shared · InteractionRuntime

在独立子进程中运行滚轮与截图交互运行时角色。

[BasicInteractionRuntime.swift](BasicInteractionRuntime.swift) 解析 `--interaction-runtime scroll|screenshot`，以 accessory 应用启动 `InteractionRuntimeSession`，通过按行 JSON 与宿主交换配置、状态和外观；截图缺少屏幕录制权限时交由宿主主进程引导。子进程只跑自己的 main run loop，不加载剪贴板、账号、采集工作台或菜单栏业务。

新增角色或消息命令时，需同步宿主侧的启动参数与解析逻辑。

[返回 Shared](../README.md) · [工程结构](../../README.md)
