# 示例 JS 插件（文本格式化助手）

演示如何通过 [manifest.json](manifest.json) 的 `settingsPages.fields` 声明式生成原生设置页，并在 [main.js](main.js) 中响应配置变更与按钮动作。

在 OneBoard **设置 → 插件 → 更多菜单 → 开发者工具** 中挂载本目录即可在侧边栏「扩展」分组看到自动生成的设置页。

[返回模板目录](../README.md)

在仓库根运行 `python3 script/tests/test_mcp_sdk.py` 可用隔离的偏好和剪贴板替身测试同一 `formatClipboard` 命令。见 [SDK 测试接口](../../_SDK/Testing/README.md)。
