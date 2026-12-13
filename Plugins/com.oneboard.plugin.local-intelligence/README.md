# com.oneboard.plugin.local-intelligence

OneBoard 官方原生 `.bundle` 插件：集成本地 MLX 小模型推理、屏幕记忆（ScreenMemory）、全盘文件索引、网页归档与本机知识问答。

## 文件

- [manifest.json](manifest.json) — 插件清单与权限声明。
- [Info.plist](Info.plist) — 原生 Bundle 元信息与入口类 `OneBoardLocalIntelligencePluginEntry`。
- [Package.swift](Package.swift) — 独立 SwiftPM 工程（`mlx-swift`、`mlx-swift-lm`、`swift-transformers`、`GRDB`）。
- [build.sh](build.sh) — 构建动态库、`mlx-swift_Cmlx.bundle` / `mlx.metallib` 并签名 `LocalIntelligence.bundle`。
- `Sources/` — 本地智能、屏幕记忆、语义嵌入与设置/检索 UI 源码。
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
