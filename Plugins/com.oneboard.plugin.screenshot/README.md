# com.oneboard.plugin.screenshot

截图、OCR、翻译与录屏官方插件（`Screenshot.bundle`），整合区域/窗口/长截图与标注、离线与 AI 文字识别、划词与面板翻译、屏幕录制与操作步骤指南导出。

## 目录结构

- `manifest.json`：插件清单（API v2、覆盖 screenshot / ocr / translation / screen-recording 能力）
- `Info.plist`：`NSBundle` 主类 `OneBoardScreenshotPluginEntry`
- `build.sh`：独立编译与签名脚本
- `Sources/`：截图、标注、OCR、翻译、录屏及步骤指南全部源码与插件入口
| [previews/](previews/README.md) | 插件详情页高保真界面插图 |
