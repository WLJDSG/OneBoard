# com.oneboard.plugin.ai-hub

OneBoard 官方原生 `.bundle` 插件：统一管理 AI 模型供应商、本地 Rust 代理运行时（`oneboard-ai-proxy`）与 Codex / Gemini / Claude / DeepSeek / WorkBuddy 官方账号。

## 文件

- [manifest.json](manifest.json) — 插件清单与能力声明。
- [Info.plist](Info.plist) — 原生 Bundle 元信息与入口类 `OneBoardAIHubPluginEntry`。
- [build.sh](build.sh) — 构建 Rust 代理与 `AIHub.bundle` 并签名。
- `ProxyRuntime/` — `oneboard-ai-proxy` Rust Cargo 工程。
- `Sources/` — AI 模型、供应商、代理调度与各官方账号源码及插件入口。
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
