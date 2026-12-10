# 功能模块

按用户功能划分代码。每个模块说明职责、入口与协作边界；小模块保留平铺结构，大模块按 Models、Services、ViewModels、Views 分层，不为统一外观创建空目录。

| 模块 | 职责 |
| --- | --- |
| [AIModels · 模型与供应商](AIModels/README.md) | 管理供应商连接、模型目录、客户端配置切换、Claude 官方账号、代理运行及本地用量。 |
| [AppUninstaller · 应用卸载残留清理](AppUninstaller/README.md) | 监听废纸篓新移入的应用包，自动扫描残留文件与系统隐私权限并支持一键移入废纸篓与重置权限。 |
| [Calendar · 日历](Calendar/README.md) | 展示月历、农历及节假日、倒数日与按日期聚合的待办。 |
| [Clipboard · 剪贴板](Clipboard/README.md) | 监听剪贴板，保存历史、收藏与模板，提供预览、搜索及向原目标粘贴。 |
| [CloudSync · 配置备份](CloudSync/README.md) | 管理目录连接、iCloud 配置备份、快照生成和恢复。 |
| [CodexAccounts · Codex 账号](CodexAccounts/README.md) | 负责官方 OAuth、账号身份、凭据、额度、客户端账号切换及隔离文本调用。 |
| [DeepSeekAccounts · DeepSeek 账号](DeepSeekAccounts/README.md) | 管理 DeepSeek API Key 账号、SQLite 凭据与余额查询，并向 AI 客户端提供模型配置。 |
| [FileStaging · 文件暂存](FileStaging/README.md) | 检测文件拖动，控制顶部暂存区，接收、展示、拖出和分享文件。 |
| [Gateway · 网关与网络配置](Gateway/README.md) | 保存网络方案、检查网络状态，通过受控 Helper 切换网关与 DNS。 |
| [GeminiAccounts · Gemini 账号](GeminiAccounts/README.md) | 负责 Google 官方 OAuth、本机 Gemini CLI 凭据同步切换及模型额度查询。 |
| [LocalIntelligence · 本地知识库](LocalIntelligence/README.md) | 统一本地小模型与已配置云端 AI 路由、全系 M 芯片内存分级、电脑空闲自动分析调度与本地知识库设置页。 |
| [Launcher · 命令面板与启动台](Launcher/README.md) | 提供全局居中命令面板、黑色磨砂全屏启动台、拼音模糊搜索与四指捏合手势。 |
| [MouseScrolling · 鼠标滚动](MouseScrolling/README.md) | 配置普通鼠标滚轮的平滑、方向、速度与缓动，管理事件接管生命周期。 |
| [NetworkCapture · 网络抓包](NetworkCapture/README.md) | 管理抓包引擎、系统代理恢复、请求检查与重放、收藏会话及 AI 工程交付。 |
| [ScreenMemory · 屏幕时光机](ScreenMemory/README.md) | 事件驱动低功耗关键帧采集、FTS5 与轻量向量混合检索、隐私黑名单与 Local RAG 记忆抽取。 |
| [ScreenRecording · 屏幕录制](ScreenRecording/README.md) | 框选区域或吸附窗口录制，支持系统声音、麦克风、暂停、录制中标注与带标注操作步骤自动生成。 |
| [Screenshot · 截图、标注与翻译](Screenshot/README.md) | 负责分屏截图、窗口选区、标注、手动长截图、OCR、贴图和翻译窗口。 |
| [SystemStatus · Mac 状态](SystemStatus/README.md) | 采集并展示网络、CPU、内存、磁盘、电池及进程信息。 |
| [TextTools · 文本与密码工具箱](TextTools/README.md) | 提供 AI 文本处理、JSON、时间戳、编码、密码运算、JWT、本机 IP 与结果阅读。 |
| [Todo · 待办](Todo/README.md) | 维护任务、截止时间、优先级、提醒、历史及待办浮窗。 |
| [Updates · 软件更新](Updates/README.md) | 基于 GitHub Releases 检查更新、展示更新日志并下载校验替换应用。 |
| [WorkBuddyAccounts · WorkBuddy 账号](WorkBuddyAccounts/README.md) | 管理官网授权账号、登录凭据、额度与每日自动签到，并向 AI 客户端提供模型配置。 |

[返回工程结构](../README.md)
