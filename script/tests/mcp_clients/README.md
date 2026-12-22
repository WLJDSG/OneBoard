# MCP 本机验收驱动

由 [test_mcp_local_access.py](../test_mcp_local_access.py) 复制到一次性的 `.build-work/mcp-live-*` 目录执行。不要直接从源码目录运行。只操作带指定路径和进程标识的签名副本。

桌面空闲且解锁时执行 `python3 script/tests/test_mcp_interaction.py --live`。本组使用中文界面、19 份签名插件、隔离偏好和可用的菜单栏位置。`--app`、`--plugins` 可指定同团队的候选应用和插件父目录。`--groups settings appearance hover schedule tools workspaces drag entries` 可分组重跑。需要已有的辅助功能与输入权限。外观组还须有屏幕录制权限，只在内存里采样测试窗口的明暗，不保存图像。若焦点或命中位置不属于测试进程，驱动停止发出输入。核对 17 个独立插件映像及知识库与屏幕记忆共用的一个引擎映像。运行前后比对真实客户端配置摘要，并发改动保留原状，须复核后重跑。

| 文件 | 用途 |
| --- | --- |
| [controls.swift](controls.swift) | 限定测试应用的辅助功能驱动，按控件和签名主体核对操作 |
| [interaction.swift](interaction.swift) | [T11 桌面回归](../test_mcp_interaction.py)的窗口、菜单、焦点与鼠标断言，仅在独立测试驱动中编译 |
| [drag.swift](drag.swift) | 在测试面板发起原生文件拖放，仅向隔离文件处理窗口或已核对的暂存投放区递交指定临时样本 |
| [recording.swift](recording.swift) | [单独的录屏实测](../test_mcp_recording.py)核对色块窗口、区域和浮窗归属，框选、关闭系统音频、开始、暂停和恢复 |
| [fixtures.py](fixtures.py) | 生成四种临时配置、对照原件和其他服务 |
| [canary.py](canary.py) | 独立的本机回声服务，验证 OneBoard 配置前后没有破坏其他服务 |
| [desktop.py](desktop.py) | 客户端进程沙箱、直接连接、撤权、内容和权限断言 |
| [settings.py](settings.py) | 四端一键配置、诊断、同名冲突、修复、还原和移除 |
| [lifetime.py](lifetime.py) | 普通管道、并发连接、撤权、变更配置标记后拒绝和明确恢复 |
| [sdk.py](sdk.py) | 独立 Python MCP SDK 的初始化、调用、撤权和重连 |
| [signed.py](signed.py) | 驱动两个自报名相同、签名标识不同的[独立客户端](../mcp_signed_client.swift)，验证待办选择、敏感操作逐次确认、跨主体读写拒绝和临时数据库，另由主驱动核对重启后本机创建权限 |
| [model.py](model.py) | 只在本机回环运行的固定模型响应，驱动客户端自己发现、发起 MCP 调用并校验返回值 |
| [codex.py](codex.py) | 应用内置 Codex 的临时 app-server 会话与服务清单 |
| [workbuddy.py](workbuddy.py) | WorkBuddy 内置程序的工具检索与真实调用 |
| [wb_sdk.py](wb_sdk.py) | WorkBuddy 的控制消息，只允许两个明确的样例工具和参数 |
| [antigravity.py](antigravity.py) | 已安装的 agy 读取共用配置并调用工具 |
| [deepseek.py](deepseek.py) | DeepSeek Harness 内置桌面宿主验证首装模板、共存、自动发现、直接连接和移除。随包无界面入口实际调用 |

## 本机运行

需要中文界面的 macOS、辅助功能权限、已有开发签名、已安装的官方文本工具与待办签名包。按项目方式从本机环境提供 `ONEBOARD_CODESIGN_IDENTITY`。测试期间会打开独立设置窗口并操作鼠标。Python 测试环境使用 `mcp==1.30.0` 和 `aiohttp==3.14.5`。仓库根目录下串行执行。

```bash
python3 script/tests/test_mcp_local_access.py --cases sdk signed settings lifetime codex workbuddy antigravity deepseek
```

默认复制 `/Applications/OneBoard.app`，可用 `--app` 指定签名候选包，`--previous-app` 指定旧版签名包以同一临时 HOME 执行回退、重启、再升级。未指定 `--cases` 时只运行独立 SDK、签名和配置界面。客户端路径、配置结构、模型协议或控件发生变化时应先核对实际安装版本。

`entries` 从菜单打开并关闭网关面板，不选择路由，再打开快捷搜索，输入固定样本、清空并按 Esc 验证焦点。另用 `python3 script/tests/test_mcp_interaction.py --live --groups shelf` 验证暂存拖放。此单项须先正常退出其他 OneBoard 实例，避免拖动时多个面板自动展开。只向测试副本的「拖入暂存」区域投放，逐次核对窗口、目标与隔空投送的位置，源文件字节必须保持一致。

录屏夹具仅使用不透明全屏合成色块，开录前核对选区标签、浮窗坐标及窗口归属。锁屏时停止实机测试。

每次启动副本前用相同的沙箱规则核对应用标识、临时目录读写、外部样本文件读写拒绝和回环模拟同步端口拒绝。预检失败即终止该轮。`signed` 等待一次实际的 60 秒写入确认超时，`lifetime` 验证手动配置、并发撤权、换标记重连拒绝与明确恢复。不要操作测试窗口或使用日常数据替代样本。

测试根、应用、偏好、数据库、插件副本和客户端 HOME 独立创建，按运行目录限定写入。模型替身只返回固定请求，禁止外部地址和真实凭据。WorkBuddy 自身另起动态回环中继。每端在配置前保存夹具原件，重复连接、核对格式化内容、撤权尝试再调用、移除后重启并调用回声服务。真实配置只比对摘要，遇到并发变化不写回。异常时先断开测试连接，再验证配置，最后回收本次临时目录。未调用到目标工具或未得到正确结果都属于失败。
