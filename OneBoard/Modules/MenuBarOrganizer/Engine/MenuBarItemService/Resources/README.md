# MenuBarItemService · Resources

XPC 服务的 Info.plist，声明 SkyLight 私有框架路径和 XPC 运行方式。

[Info.plist](Info.plist) 设置 `ThawSkyLightFrameworkPath`，并通过 `XPCService` 指定 JoinExistingSession、NSRunLoop 与 Application 服务类型；键名保留上游 Thaw 前缀，供引擎的 SharedConstants 读取；该 plist 只承载运行参数，不包含账号或用户数据。

XPCService 配置与上游一致；OneBoard 打包时把服务 bundle 放入 XPCServices 并单独签名。

[返回 MenuBarItemService](../README.md) · [工程结构](../../../../../README.md)
