# MCP 分模块隔离回归

由上级目录的 [test_mcp_coverage.py](../test_mcp_coverage.py) 串行编译，源文件不会进入官网版或插件发布包。

- [fixtures.py](fixtures.py) 构建独立测试应用、临时签名接收器和文件、偏好、网络沙箱。
- [CoverageWire.swift](CoverageWire.swift) 复用 [MCP stdio 层](../mcp_stdio.swift)。先自检工作目录、越界读写、链接和网络，再接受控制管道指定的一次调用。工具无请求参数。
- [HostRoutes.swift](HostRoutes.swift) 逐项校验宿主动态调用的接收方、参数、回退、停用和重载。
- [DispatchReceiver.m](DispatchReceiver.m) 接收固定动作，替代 Helper 和其他外部副作用。
- [LauncherRoutes.swift](LauncherRoutes.swift) 在加载的插件内经启动器实际检索与取消路径调用宿主桥接。
- [HostSurfaces.swift](HostSurfaces.swift) 核验设置、菜单、快捷键、访达与小组件的状态和回读。
- [HostData.swift](HostData.swift) 运行 GRDB 迁移、空间回收、备份、恢复失败回滚和模拟同步。
- [HostServices.swift](HostServices.swift) 覆盖系统能力替身、服务启停、更新状态机、四端配置保护、授权及审计。
- [HostTheme.swift](HostTheme.swift) 测试主题编辑、目录归属、JSON、CSS 和 ZIP 往返及失败保留。
- [plugins.py](plugins.py) 编译官方插件源码。对接系统的少数调用使用有位置与次数检查的临时替身。
- [TextTools.swift](TextTools.swift) 验证文本工具、共享引擎与本地回退。
- [Devices.swift](Devices.swift) 验证滚轮事件、帧率、资源样本、端口保护与菜单生命周期。
- [SystemTools.swift](SystemTools.swift) 验证卸载残留预览和授权，以及网关配置与切换。
- [Launcher.swift](Launcher.swift) 验证命令、检索、布局及异步回复丢弃。
- [Clipboard.swift](Clipboard.swift) 验证内存样例、剪贴板保留、粘贴取消及历史读写。
- [Schedule.swift](Schedule.swift) 验证节假日、四项组合设置、天气、系统事件、提醒、待办与小组件。
- [EventDevices.swift](EventDevices.swift) 替代日历和提醒事项设备，保留事件与通知业务逻辑。
- [FixtureHTTP.swift](FixtureHTTP.swift) 以固定响应驱动私有 URLSession，未匹配的请求按断网处理。
- [FixtureHost.swift](FixtureHost.swift) 最小插件宿主，只接受夹具数据，拒绝实际系统操作。
- [Workflow.swift](Workflow.swift) 用临时图片、Vision、本地模拟翻译和待办库验证多步授权、中途撤权及重复提交。
- [Screenshot.swift](Screenshot.swift) 验证选区、标注、长图、导出、历史和录制停用，故障时回读保留的原片。
- [RecordingInput.swift](RecordingInput.swift) 只向测试编译单元的真实视频写入器提交合成帧，禁止启动系统采集。
- [Files.swift](Files.swift) 核对压缩包、重命名、多媒体、PDF、格式转换、越界与批处理失败清理。
- [Staging.swift](Staging.swift) 验证暂存去重、书签、缩略图、灵动岛启停和互传请求与回退。
- [TransferDevices.swift](TransferDevices.swift) 在内存中提供传输、接收询问和拖动输入，不读取真实网络、媒体与拖动板。
- [Finder.swift](Finder.swift) 校验访达协议接管、回退与重连、菜单、模板、普通书签和预览边界。
- [Capture.swift](Capture.swift) 用离线样本与模拟引擎验证会话、脱敏、拒绝、停用和真实守护进程的租约回收。
- [NetworkSettings.swift](NetworkSettings.swift) 给测试版代理恢复器提供专用的临时设置文件，固定服务名，不调用系统配置工具。
- [Remote.swift](Remote.swift) 用易失设备库和合成视频帧核对远程桌面配对、时限、断线重连与控制权。
- [AI.swift](AI.swift) 隔离测试模型路由、翻译、用量与配置还原，以及凭据预检、切换、失败保护和各来源额度。
- [Intelligence.swift](Intelligence.swift) 对知识库与屏幕记忆验证索引、知识条目、网页归档、隐私过滤、启停和引擎释放。
- [IntelligenceDevice.swift](IntelligenceDevice.swift) 为本地智能测试提供离线模型、权限、图片与 DOM 替身，记录路由和释放。
- [SDK.swift](SDK.swift) 验证原生和脚本插件的实际调用、拒权、配置隔离、停用、安装与回退。
- [sdk.py](sdk.py) 在受控构建目录生成开发签名的示例包、旧插件、损坏样本和隔离宿主。
- [scope.py](scope.py) 锁定测试目录，仅回收本次创建或经用户、文件标识和锁校验的中断任务。
- [coverage.json](coverage.json) 按清单行列出必测场景，并按执行次数分组列出断言名。
- [evidence.py](evidence.py) 校验场景、断言计数、业务源码摘要、版本和逐模块结果。

## 准备和运行

使用 macOS 15 以上系统、项目 Swift 与 Rust 工具链和 Python 3.9 以上版本。保持 Python 断言开启。完整回归需要可用的 `ONEBOARD_CODESIGN_IDENTITY`、本机的 ffmpeg、项目构建过的 OpenSSL、7zz、WebRTC 和 WebP 工具缓存，以及已解析的 SwiftPM 和 Cargo 依赖。入口按所选场景串行刷新 SwiftPM 对象和 Rust 动态库，缺少依赖时停止。按顺序在仓库根执行。

```sh
python3 script/tests/test_mcp_evidence.py
nice -n 10 python3 script/tests/test_mcp_coverage.py
```

`--cases routes` 仅复测动态分派。`--cases sdk_native sdk_trust lifecycle sdk_package sdk_rollback` 检查第三方模板和生命周期。控制进程只传递一次性授权管道，MCP 版本 `2025-11-25`，场景契约 1。每个测试进程可见且只能使用一个无参数动作。单次 RPC 限时 35 秒，带 Vision 的组合流程限时 90 秒，构建另行限时。所有用例只允许处理独立目录下的合成数据和本次创建的临时资源，系统权限及外部服务通过各组固定替身注入。读写越界、网络、跨主体授权、清理和故障参数均需拒绝。

## 证据

报告包含宿主、官方插件、SDK 模板和共享内核的代码及清单摘要。校验时会重新读取工作区。构建缓存与文档不参加摘要计算。报告用于判断当前源码与本地运行记录是否一致，签名、安装和用户交互须另行验收。

每组结束后原子更新 `.build-work/mcp-ob-run-*.json`，记录版本、目录与测试摘要、分组耗时、失败步骤、错误类型、逐项断言和各模块结果。使用 `python3 script/tests/test_mcp_coverage.py --verify-report <本次完整报告>` 核对。局部运行标为 `partial`。缺少场景、漏执行任一断言、次数不符、报告过期或控制试验失败均无法通过。新增测试须人工核对每条断言和执行次数，再更新 [coverage.json](coverage.json)。路由接收器只证明分派结果，业务回读和桌面实测分别记在[全功能覆盖清单](../../../docs/架构与技术/MCP全功能自动化覆盖清单.md)。

正常退出和异常返回都回收测试目录。强制中断后由下次运行核验目录名、归属、文件标识、独占锁和缓存链接目标，保留运行中的目录和后来修改的链接。执行[负向对照](../test_mcp_evidence.py)可验证中断回收及报告拒绝条件。实机运行使用独立的 [T11 驱动](../test_mcp_interaction.py)，不会随本目录的隔离回归启动。
