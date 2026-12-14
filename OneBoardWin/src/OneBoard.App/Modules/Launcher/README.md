# Modules/Launcher

全局居中命令面板核心服务（`hot` 级，严禁扩展为全屏启动台）。

## 文件

- `LauncherCommandService.cs`：注册并检索插件动作，优先调用 `CoreRust` 评分排序并分发执行。
