# 插件测试支持

供独立开发测试目标注入临时依赖、调用真实动作并断言状态。

- [PluginTestSupport.swift](PluginTestSupport.swift) 提供 `OneBoardPluginTestAdapter`、`OneBoardPluginTestFiles` 和 `OneBoardPluginTestHandles`，只用 `-D ONEBOARD_SDK_TESTING` 编译进独立测试可执行文件。不要加入发布插件或应用目标。

跨步骤传递测试对象使用随机句柄。句柄绑定测试主体和连接，闲置 300 秒过期。每个容器最多保留 16 项，优先移除最近最少使用的空闲项。重复借用或没有空位时拒绝，停止后丢弃迟到结果。实际调用见[截图到待办回归](../../../script/tests/mcp_coverage/Workflow.swift)。

参见[接入与验收](../../../docs/架构与技术/跨平台插件SDK与通信协议.md#6-开发测试接口)、[脚本回归](../../../script/tests/test_mcp_sdk.py)和[原生示例](../../_Templates/sample-native-plugin/README.md)。
