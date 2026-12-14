# 官方插件更新日志

本文件专门记录 OneBoard 官方外部插件（`Plugins/`）每个发布版本的变更内容，与主程序 [CHANGELOG.md](../CHANGELOG.md) 物理分离；`script/release_plugins.sh` 发版时会自动提取对应版本段落同步至 `WLJDSG/OneBoard-Plugins` Release Notes。

## [1.0.10] - 2026-12-14

### 修复
- 同步 `OneBoardPluginSDK` 主题单双列布局、界面密度、卡片像素圆角/透明度/模糊度/阴影/留白缩放、按钮形状大小与开关/字体/文字色渲染，并修复 `外观与主题工坊`（`com.oneboard.plugin.theme-studio`）画布开关状态同步与套娃卡片问题

## [1.0.9] - 2026-12-14

### 优化
- 全量其余 13 个官方原生插件（`ai-hub` / `system-status` 升至 v1.0.2，`app-uninstaller` / `calendar` / `file-staging` / `gateway` / `launcher` / `local-intelligence` / `mouse-scrolling` / `network-capture` / `screenshot` / `text-tools` / `todo` 升至 v1.0.1）基于新版 `OneBoardPluginSDK` 重新编译，全面支持实时跟随宿主动态主题色板、卡片风格与按钮风格

## [1.0.8] - 2026-12-14

### 新增
- `外观与主题工坊`（`com.oneboard.plugin.theme-studio` v1.0.0）：独立可选官方插件，提供主题预设切换、`.obtheme.zip` 一键导出与拖拽导入，以及真实窗口 Figma 实时画布入口

### 修复
- `剪贴板`（`com.oneboard.plugin.clipboard` v1.0.1）：修复按 `Option + V` 打开顶部剪贴板后，鼠标不在面板内时再次按 `Option + V` 无法关闭的问题，并同步接入新版插件 SDK 主题桥接
