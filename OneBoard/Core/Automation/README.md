# 自动化服务

在宿主内部按授权选择已启用的签名插件，管理请求队列与提交权限。

- [AutomationContract.swift](AutomationContract.swift) 通过共享内核读取契约，校验工具参数、插件返回值和错误。
- [AutomationBroker.swift](AutomationBroker.swift) 管理会话、可见目录、资源预算、停用和提交前撤销。
- [AutomationJobRegistry.swift](AutomationJobRegistry.swift) 管理绑定主体与数据域的有界长任务状态、取消与临时目录清理。
- [HostCapabilityRouter.swift](HostCapabilityRouter.swift) 统一路由全部宿主与 19 个官方插件的风险分级能力（状态、计算、打开页面与受限本地操作）。
- [AutomationSession.swift](AutomationSession.swift) 保存授权范围、会话游标、写入许可与取消状态。
- [MCPListener.swift](MCPListener.swift) 接受经校验的本机连接，限制并发、字节数和消息速率。
- [MCPPacket.swift](MCPPacket.swift) 调用共享内核解析消息，生成脱敏主体及协议响应。
- [MCPLink.swift](MCPLink.swift) 管理初始化、工具发现、取消和连接回收。
- [MCPInvocation.swift](MCPInvocation.swift) 对接单项授权、待办范围、预览确认和结果。
- [ToolAccessController.swift](ToolAccessController.swift) 管理主开关、暂停、过期和审计生命周期。
- [ToolAccessState.swift](ToolAccessState.swift) 定义会话、权限、选择范围和匿名审计字段。
- [ToolAccessGrants.swift](ToolAccessGrants.swift) 按签名主体恢复基础访问和本机新建权限，管理单条待办范围。
- [ToolAccessStorage.swift](ToolAccessStorage.swift) 保管本机授权设置、审计快照与私有原子文件。
- [MCPClientDiscovery.swift](MCPClientDiscovery.swift) 只读识别四款客户端及共享配置位置，校验桥接程序。
- [MCPClientConfiguration.swift](MCPClientConfiguration.swift) 核对条目归属，保存可逆差异并恢复中断操作。
- [MCPConfigDisk.swift](MCPConfigDisk.swift) 核对文件路径、权限、原子交换和并发变更。
- [ToolClientManager.swift](ToolClientManager.swift) 驱动客户端检测、配置、修复、移除和还原。
