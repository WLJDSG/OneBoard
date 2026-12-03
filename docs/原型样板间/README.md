# OneBoard 全模块高保真原型样板间（Hi-Fi Prototype）

长期可演进的原生 SwiftUI 高保真原型基座，直接编译仓库真实的 [SettingsDesign.swift](../../OneBoard/Core/Theme/SettingsDesign.swift) 与 [FeaturePanelDesign.swift](../../OneBoard/Core/Theme/FeaturePanelDesign.swift)，1:1 还原 OneBoard 全部现有界面骨架，并已纳入 [功能演进与体验增强方案](../方案设计/功能演进与体验增强方案.md) 中的 7 大新增模块。

后续任何新功能或改版，均可直接在此样板间的对应页面内增量设计与交互验收，确认后再迁入正式 `OneBoard/Modules/`。

## 运行与批量渲染

```bash
# 打开可交互原生 macOS 样板间窗口（支持深浅色切换、「高亮本次新增」开关与全页面真实交互）
bash docs/原型样板间/run-preview.sh

# 一键批量原生离屏渲染全部核心页面 PNG 到 预览/ 目录
bash docs/原型样板间/run-preview.sh --render-all
```

编译产物与模块缓存位于 `.build-work/oneboard-prototype/`，不影响已安装 OneBoard 或 `build/OneBoard.dmg`。

## 覆盖范围（全部现有模块 + 7 大新增模块）

| 窗口形态 | 覆盖的现有模块 | 纳入的新增模块 |
| --- | --- | --- |
| 设置窗口 | 完整 4 大分组 15 个真实 Tab（历史记录、翻译与识图、日程、文件与 Finder、启动器、鼠标滚动、Mac 状态、网关、Agent 客户端、供应商、App 设置、快捷键 6 行实体键盘、授权、iCloud 同步、关于） | **模块七**（安全输入精准提示条 + 速启触发修饰键一键切换 + 点击键帽绑定 Sheet） |
| 开发工具箱 | AI 文本（润色/摘要/解释报错）、开发工具（JWT/JSON/时间戳/加解密）、本机 IP | **模块六**（文本 Diff 实时对比、正则实时测试、Cron 表达式解析、UUID/ULID 生成、二维码生成与扫码） |
| 菜单栏 / 命令面板 / 启动台 | 主菜单栏浮窗、命令面板（含 Spotlight 文件搜索）、全屏启动台 | **模块四**（`cb` 深度历史与图片 OCR 检索、内联工具扩展、`tr` 翻译与 `ask` 快问）+ **模块七**菜单栏提示联动 |
| 剪贴板 & 刘海暂存 | 顶部剪贴板（筛选/收藏/变量模板）、顶部刘海暗色暂存区（AirDrop） | **模块二**（图片后台 OCR 检索 + 贴图/二次标注/复制文字/AI 解释）+ **模块五**（一键打包 ZIP / 图片压缩转 WebP / 批量清除 EXIF） |
| 日程 / 状态 / 小组件 / 录屏 / 抓包 | 日程月历待办、Mac 状态与 4 设备电量、桌面小组件、录屏预览、抓包/翻译入口 | **模块三**（今日待办 & 倒数日交互勾选小组件）+ **模块一**（首尾裁剪双滑块、原生 GIF 导出、按键回显） |

## 目录结构

| 路径 | 用途 |
| --- | --- |
| [Sources/](Sources/README.md) | 样板间模型、外壳、分页面源码与渲染宿主 |
| [预览/](预览/README.md) | 由 `--render-all` 原生离屏渲染的高清 PNG 效果图 |
| [run-preview.sh](run-preview.sh) | 编译、交互运行与批量渲染脚本 |

[返回文档导航](../README.md)
