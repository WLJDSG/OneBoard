# 官方插件更新日志

本文件专门记录 OneBoard 官方外部插件（`Plugins/`）每个发布版本的变更内容，与主程序 [CHANGELOG.md](../CHANGELOG.md) 物理分离；`script/release_plugins.sh` 发版时会自动提取对应版本段落同步至 `WLJDSG/OneBoard-Plugins` Release Notes。

## [1.0.18] - 2026-12-19

### 截图、OCR、翻译与录屏（`com.oneboard.plugin.screenshot` v1.0.8）

- 修复 Apple 翻译连续编辑时卡在「正在翻译」的问题。停止输入后，Apple、Google、AI 分别等待 0.15、0.6、0.8 秒再翻译，粘贴、划词和手动翻译立即提交。
- Google 翻译短时复用相同译文，遇到限流会暂停请求，可直接切换到 Apple 翻译。

## [1.0.17] - 2026-12-19

### 新增与优化

- 截图、OCR、翻译与录屏（`com.oneboard.plugin.screenshot` v1.0.7）在切换语言或停止输入 0.6 秒后自动翻译。Google 和 AI 翻译会将原文发送到所选服务，AI 请求可能产生费用。

### 修复

- 截图、OCR、翻译与录屏（`com.oneboard.plugin.screenshot` v1.0.7）修复 Apple 等英文短词触发系统选语言弹窗的问题，取消翻译时保留已有译文并停止显示失败提示。

## [1.0.16] - 2026-12-19

### 修复

- 截图、OCR、翻译与录屏（`com.oneboard.plugin.screenshot` v1.0.6）修复 Apple 翻译自动检测时将 AGENTS 等英文原文翻译成英文导致失败的问题。中英文同语种时自动切换翻译方向，保留手动指定的源语言。

## [1.0.15] - 2026-12-19

### 新增与优化

- `全局搜索与启动台`（`com.oneboard.plugin.launcher` v1.0.8）快捷搜索支持中英文和拼音查找系统设置并按回车打开对应面板，启动台支持鼠标横滚翻页、框选后整组拖动和合并文件夹，起拖时图标从原位聚拢并显示数量，松手时分别展开到新位置，整组只占一格，其他图标实时让位，松手保存，并调整四指捏合时的图标绘制。
- `本地知识库与屏幕记忆`（`com.oneboard.plugin.local-intelligence` v1.1.5）文件索引默认支持本机及 NAS 图片的中英文文字与画面标签检索，重复图片复用识别结果，修复顶部标签边缘点击无响应，按选定来源检索并围绕命中内容截取长段落，移除回答开头的多余标题，目录改用系统多选面板，显示后台扫描状态，先写入本机文件并按批索引 NAS，批量检查变化和清理旧片段，修复大型 Office 文档解压停顿与漏页，跳过运行日志，优先提取有来源的文档知识。
- `剪贴板`（`com.oneboard.plugin.clipboard` v1.0.4）打开前记住粘贴目标，焦点恢复后再粘贴，修复首次使用及 TIFF 图片偶尔无法粘贴的问题。

## [1.0.14] - 2026-12-18

### 新增与优化
- `本地知识库与屏幕记忆`（`com.oneboard.plugin.local-intelligence` v1.1.0）：文件监听与周期增量扫描独立于录屏采集启停，并修复批量待索引队列超过 16 项时丢弃剩余文件的问题；检索引入 RRF 融合并支持单文件保留最多 3 个最相关片段，接入本地精排器与最多 2 轮 Agentic RAG（换词重搜、大纲查看、按片段精读），问答上下文追加命中文档完整章节大纲以准确回答长文档跨章节问题
- `本地知识库与屏幕记忆`（`com.oneboard.plugin.local-intelligence` v1.1.0）：离线网页归档升级为 `index.md`（含 `author`/`excerpt`/`snapshot` frontmatter 与干净正文）+ `snapshot.html` + `assets/` 双轨落盘，升级正文容器评分与元数据提取、懒加载图片/`srcset`/内联图本地化及 SPA 稳定性等待；新增内置双模离线阅读器（纯净阅读 / 原始快照切换、禁网加载本地快照、图片离线可见、正文外链交由默认浏览器打开），归档 HUD 预览与知识库卡片「离线版」统一接入；修复归档索引标题重复、原始快照因远程 `<base>` 导致本地图片裂图及宿主迁移占位冲突导致跳过建表的问题

## [1.0.13] - 2026-12-15

### 优化与修复
- `网关`（`com.oneboard.plugin.gateway` v1.0.3）：将菜单栏浮窗与设置页中的网关切换状态提示改为非占位悬浮 Toast，成功提示 2.2 秒自动消失（支持点击立即关闭），仅在正在切换的配置行显示进度指示器；修复激活态卡片误显转圈及底栏多 DNS 截断显示问题（改为「主 DNS +N」并支持悬停查看完整列表）；将 Helper 安装/卸载改为异步后台执行并在授权结束后拉回设置窗，同时支持操作防重入、取消静默复位与统一 Team ID 签名
- `快捷搜索与启动台`（`com.oneboard.plugin.launcher` v1.0.3）、`平滑滚轮`（`com.oneboard.plugin.mouse-scrolling` v1.0.3）、`截图、OCR、翻译与录屏`（`com.oneboard.plugin.screenshot` v1.0.5）：修复关闭辅助功能权限时 `CGEventTap` 回调在无权限下重复自启导致全机键鼠卡死的问题；优化截图选区支持整条边缘命中缩放并随边缘/四角/选区内部动态切换对应光标

## [1.0.12] - 2026-12-15

### 修复
- `OneBoardPluginSDK`：修复 `PluginAIModelPicker` 的 `PluginAIMenuActionTarget.perform(_:)` 与 `NSObject.perform(_:)` Objective-C selector 冲突导致点击下拉模型菜单项无法选中的问题（同步重编 `com.oneboard.plugin.screenshot`、`com.oneboard.plugin.text-tools`、`com.oneboard.plugin.network-capture` 升至 v1.0.4）

## [1.0.11] - 2026-12-15

### 修复与优化
- `OneBoardPluginSDK` 新增统一 `PluginAIBridge` 与原生分组 `NSMenu` 版 `PluginAIModelPicker`，收口跨插件 AI 模型列表协议解析，并提供「未启用 AI 中心 / 未配置模型 / 已就绪」三态优雅降级与一键跳转入口
- `AI 模型与账号中心`（`com.oneboard.plugin.ai-hub` v1.0.4）：`listModels` 改为按需异步拉取并短时缓存各已配置供应商与官方账号的真实模型目录（自定义 API、DeepSeek、OpenAI/Codex、Gemini、WorkBuddy）并按供应商分组
- `截图、OCR、翻译与录屏`（`com.oneboard.plugin.screenshot` v1.0.3）：修复 AI 翻译模型下拉框因 JSON 格式不匹配始终只显示「未选择模型」的问题，接入统一三态降级与 `optionalCapabilities` 声明，并对齐宿主 Team ID 签名以恢复全局快捷键
- `文本与密码工具`（`com.oneboard.plugin.text-tools` v1.0.3）：迁移至 SDK 统一 `PluginAIModelPicker`，补全 AI 中心未启用与未配置模型时的状态提示与可用性校验
- `网络抓包`（`com.oneboard.plugin.network-capture` v1.0.3）：支持离线自签本地根 CA 并在证书信任后向 `oneboard-capture` 透传 MITM 参数，解决 HTTPS 仅显示 `CONNECT` 无正文的问题；「设备与证书」提供一键安装并信任证书及授权后窗口回前；AI 助手接入统一 `PluginAIModelPicker` 并补全 `optionalCapabilities` 声明
- `剪贴板`（`com.oneboard.plugin.clipboard` v1.0.3）：剪贴板速览移除「复制文字」与「1:1 原图」按钮，改为支持直接在图片上滑动选字复制（VisionKit 实况文本）；支持点击非剪贴板区域自动关闭顶部浮窗，并对齐宿主 Team ID 签名以恢复全局快捷键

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
