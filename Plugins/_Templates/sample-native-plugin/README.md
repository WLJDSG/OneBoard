# 原生插件示例 · 文本长度

演示旧命令和可选异步接口如何共用一个只读动作。示例在独立、临时签名的开发测试宿主中运行。

- [manifest.json](manifest.json) 声明插件 ID、版本、入口、空权限和示例动作 `example.text_size`。
- [Info.plist](Info.plist) 随 bundle 签名。插件 ID、版本、协议版本和动作列表需与外层清单一致。
- [TextSize.swift](TextSize.swift) 实现原有 `measure` 命令、异步调用和取消。两条路径共用解析和计数，停用时取消全部工作。

输入仅接受 `{"text":"灯💡"}` 这种单字段对象，文字上限为 4096 个 UTF-8 字节。该输入的结果是 `{"characters":2,"utf8Bytes":7}`。旧入口直接返回结果，异步入口把它放入 `result`。只读动作不调用写入许可。任务槽已满或请求 ID 重复时返回 `BUSY`，取消返回 `CANCELLED`，每次提交最多回复一次。

## 运行与检查

在仓库根目录先按[隔离回归准备步骤](../../../script/tests/mcp_coverage/README.md)编译宿主和共享库，用本机已有的开发签名设置 `ONEBOARD_CODESIGN_IDENTITY`。运行 `nice -n 10 python3 script/tests/test_mcp_coverage.py --cases sdk_native sdk_trust lifecycle sdk_package sdk_rollback`。

[构建脚本](../../../script/tests/mcp_coverage/sdk.py)在临时目录生成测试宿主、两个版本的签名包和旧协议接收器。[验收代码](../../../script/tests/mcp_coverage/SDK.swift)对照返回值、拒绝、停用、重复请求、版本替换和回退。只给独立测试进程选定场景，正式应用的授权目录应拒绝该示例。无需改用户配置或安装到日常宿主。

## 接入自己的项目

更换反向域名 ID、包名、入口类和动作名，复用 [SDK](../../_SDK/README.md) 的可选接口。原生进程内代码需匹配宿主签名团队。自行签名、声明动作、开发链接或成功加载 UI 都不授予用户 MCP 权限。未经审批或缺少隔离的第三方动作保持关闭。新功能按[测试约定](../../../docs/架构与技术/跨平台插件SDK与通信协议.md#6-开发测试接口)提交状态断言、拒绝与回退证据。

