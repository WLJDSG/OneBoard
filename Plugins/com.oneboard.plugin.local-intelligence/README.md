# com.oneboard.plugin.local-intelligence

开启文件索引后，已选范围内的 PNG、JPG、JPEG、HEIC、WebP 默认参与本地中英文 OCR 和画面分类。每张图片最多 24 MiB、1 亿像素，识别时长边限制为 1600 像素，重复内容复用结果。分类标签支持常见场景检索，不能覆盖任意画面描述。

OneBoard 官方原生 `.bundle` 插件：集成本地 MLX 小模型推理、屏幕记忆（ScreenMemory）、全盘文件索引、网页归档与本机知识问答。

文件索引保存可检索的原文片段。配置 NAS 后先处理本机增量，网络文件按批入库，后台扫描状态显示在「文件与范围」。知识库单独提取有来源的记录。开启自动整理后，手动增量扫描完成时还会从符合条件的文档中提取最多 8 条原文摘要，空闲整理优先处理知识，再回填向量。选择本地或 NAS 目录时使用系统目录面板。

## 文件

- [manifest.json](manifest.json) — 插件清单与权限声明。
- [Info.plist](Info.plist) — 原生 Bundle 元信息与入口类 `OneBoardLocalIntelligencePluginEntry`。
- [Package.swift](Package.swift) — 独立 SwiftPM 工程（`mlx-swift`、`mlx-swift-lm`、`swift-transformers`、`GRDB`）。
- [build.sh](build.sh) — 构建动态库、`mlx-swift_Cmlx.bundle` / `mlx.metallib` 并签名 `LocalIntelligence.bundle`。
- `Sources/` — 本地智能、屏幕记忆、语义嵌入与设置/检索 UI 源码。
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
