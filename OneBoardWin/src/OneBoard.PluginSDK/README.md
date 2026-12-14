# OneBoard.PluginSDK

OneBoard Windows 端跨平台插件契约、清单校验、权限守卫与插件市场验签库（向后兼容 `pluginApiVersion: 2`）。

## 文件

- `OneBoard.PluginSDK.csproj`：`.NET 10` 类库工程配置。
- `PluginManifestV2.cs`：三级插件枚举（`hot` / `lazy` / `isolatedProcess`）、13 项权限常量、前向兼容权限反序列化器与 v2 `manifest.json` 模型。
- `PluginManifestValidator.cs`：插件清单 ID、API 版本、语义化宿主最低版本与 Windows 入口校验。
- `PluginPermissionGuard.cs`：最小权限运行时守卫与不可信高危权限强制隔离校验。
- `IOneBoardPlugin.cs`：进程内原生插件生命周期状态机与统一契约接口。
- `PluginCatalogClient.cs`：`catalog-windows.json` 解析与安装前 SHA-256 + Ed25519 签名校验闭环。
