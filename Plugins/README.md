# Plugins · 官方外部插件源码

存放所有独立于 OneBoard 本体发布的官方插件源码，与 `OneBoard/` 目录物理隔离：

- 发布 OneBoard 新版本时，**不会**编译或打包本目录。
- 发布或更新某个插件时，只需执行 `bash script/release_plugins.sh --plugin <目录名> --version <版本号>`，**不会**重编 OneBoard 本体，也不重编未改动的其他插件；若插件目录含 `build.sh`，脚本会自动在临时目录编译签名原生 `.bundle` 再打入 `.obplugin.zip`。
- 插件更新说明统一维护在 [CHANGELOG.md](CHANGELOG.md)（与主程序更新日志分离），发布时自动提取对应版本段落作为 Release Notes。
- 发布产物托管在公开仓库 `WLJDSG/OneBoard-Plugins` 的 GitHub Releases（客户端默认拉取其 `catalog.json` 并执行 Ed25519 验签）。

## 目录清单

| 目录 | 类型 | 说明 |
| --- | --- | --- |
| [_SDK](_SDK/README.md) | 共享 SDK | 原生 `.bundle` 插件共用的 `@objc` 宿主桥接协议、进程执行器与 OneBoard 视觉组件（打包自动忽略） |
| [_Templates](_Templates/README.md) | 开发模板 | 主题包 `theme.json` 与声明式 JS 插件开发模板（打包自动忽略） |
| [com.oneboard.plugin.app-uninstaller](com.oneboard.plugin.app-uninstaller/README.md) | 原生 `.bundle` | 应用卸载残留清理 |
| [com.oneboard.plugin.mouse-scrolling](com.oneboard.plugin.mouse-scrolling/README.md) | 原生 `.bundle` | 鼠标平滑滚动与方向配置 |
| [com.oneboard.plugin.gateway](com.oneboard.plugin.gateway/README.md) | 原生 `.bundle` | 网关与网络配置直切 |
| [com.oneboard.plugin.network-capture](com.oneboard.plugin.network-capture/README.md) | 原生 `.bundle` | HTTP/HTTPS 实时抓包、断点调试与 Mock 工作台 |
| [com.oneboard.plugin.system-status](com.oneboard.plugin.system-status/README.md) | 原生 `.bundle` | 菜单栏实时网速、CPU/内存、端口急救箱与多设备电量 |
| [com.oneboard.plugin.todo](com.oneboard.plugin.todo/README.md) | 原生 `.bundle` | 待办事项、到期提醒与 Apple 提醒事项同步 |
| [com.oneboard.plugin.calendar](com.oneboard.plugin.calendar/README.md) | 原生 `.bundle` | 菜单栏日历、7 天天气、农历与节假日、倒数日与系统日历同步 |
| [com.oneboard.plugin.text-tools](com.oneboard.plugin.text-tools/README.md) | 原生 `.bundle` | AI 文本处理、JSON、时间戳、编解码、密码运算、JWT 与本机 IP |
| [com.oneboard.plugin.clipboard](com.oneboard.plugin.clipboard/README.md) | 原生 `.bundle` | 剪贴板历史、图片 OCR 与顶部速览条 |
| [com.oneboard.plugin.finder-enhancements](com.oneboard.plugin.finder-enhancements/README.md) | 原生 `.bundle` | 访达、桌面与废纸篓右键菜单及编辑预览 |
| [com.oneboard.plugin.file-staging](com.oneboard.plugin.file-staging/README.md) | 原生 `.bundle` | 灵动岛文件暂存区与扫码局域网互传 |
| [com.oneboard.plugin.file-processing](com.oneboard.plugin.file-processing/README.md) | 原生 `.bundle` | 归档、批量命名、图片、PDF、影音与隐私清理 |
| [com.oneboard.plugin.screenshot](com.oneboard.plugin.screenshot/README.md) | 原生 `.bundle` | 区域/窗口/长截图与标注、OCR 文字识别、划词与面板翻译、屏幕录制与操作指南导出 |
| [com.oneboard.plugin.launcher](com.oneboard.plugin.launcher/README.md) | 原生 `.bundle` | 全局居中命令面板、黑色磨砂全屏启动台、拼音模糊搜索与四指捏合手势 |
| [com.oneboard.plugin.ai-hub](com.oneboard.plugin.ai-hub/README.md) | 原生 `.bundle` | AI 模型供应商、本地 Rust 代理运行时与 Codex / Gemini / Claude / DeepSeek / WorkBuddy 官方账号 |
| [com.oneboard.plugin.local-intelligence](com.oneboard.plugin.local-intelligence/README.md) | 原生 `.bundle` | 本地问答、文件索引与网页归档，共享 MLX 引擎 |
| [com.oneboard.plugin.screen-memory](com.oneboard.plugin.screen-memory/README.md) | 原生 `.bundle` | 屏幕记忆、回想、保留期限和隐私黑名单 |
| [com.oneboard.plugin.remote-desktop](com.oneboard.plugin.remote-desktop/README.md) | 原生 `.bundle` | 远程桌面开发版，独立 Mac 共享引擎、主控与按设备授权 |
| [com.oneboard.plugin.theme-studio](com.oneboard.plugin.theme-studio/README.md) | 原生 `.bundle` | 可选外观与主题工坊：Figma 实时画布、CSS 覆写、主题预设与 `.obtheme.zip` 一键分享 |

## 新增官方插件约定

1. 目录命名使用 Reverse-DNS 插件 ID（例如 `Plugins/com.oneboard.plugin.my-tool/`）。
2. 目录内必须包含符合 v2 规范的 `manifest.json`（及 `README.md`）：
   - JS 插件（`kind: "js"`）：提供 `main.js`。
   - 原生 `.bundle` 插件（`kind: "nativeBundle"`）：提供 `Info.plist`、`Sources/` 与 `build.sh`（引用 `Plugins/_SDK/OneBoardPluginSDK.swift`）。
3. 增量发布单个插件：
   ```bash
   bash script/release_plugins.sh --plugin com.oneboard.plugin.app-uninstaller --version 1.0.0
   ```
   本地试跑不上传：加 `--dry-run`。

[返回仓库根](../README.md)
