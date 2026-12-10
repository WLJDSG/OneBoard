# Tests · Modules
按 OneBoardKit 功能模块分组的回归测试，目录名与 `OneBoard/Modules` 对应，新增测试放入对应模块目录。
## 文件
- [AIModels](AIModels/) — 模型选择、客户端配置写入、代理协议转换、额度与用量。
- [Calendar](Calendar/) — 月历滚动、待办角标、菜单栏日历交互。
- [Clipboard](Clipboard/) — 粘贴生命周期、预览缩略图、搜索查询。
- [CloudSync](CloudSync/) — 配置备份/恢复、日历网格、长截图与翻译预设配置。
- [CodexAccounts](CodexAccounts/) — OAuth、凭据存储、账号/工作区切换、额度窗口与文本桥。
- [DeepSeekAccounts](DeepSeekAccounts/) — API Key 账号、余额解析与视图模型生命周期。
- [FileStaging](FileStaging/) — 拖动检测、顶部/刘海暂存区、Finder 拖放与缩略图队列。
- [Gateway](Gateway/) — 网络方案解析、Helper 能力与授权、网关/DNS 切换。
- [GeminiAccounts](GeminiAccounts/) — Gemini CLI 凭据、OAuth、Antigravity 隔离账号与额度。
- [Launcher](Launcher/) — 拼音模糊匹配、内联即时工具与启动台布局持久化。
- [LocalIntelligence](LocalIntelligence/) — 硬件分级推荐、本地模型目录、引擎路由与 MLX Runner 生命周期。
- [MouseScrolling](MouseScrolling/) — 滚轮平滑动画、事件投递与参数持久化。
- [NetworkCapture](NetworkCapture/) — 抓包请求表格、脱敏、HAR/curl 导入与重放。
- [ScreenRecording](ScreenRecording/) — 录屏状态、耗时格式化、配置默认值与屏幕标注存储。
- [Screenshot](Screenshot/) — 截图/窗口选区、标注渲染、长截图、放大镜、历史与翻译。
- [SystemStatus](SystemStatus/) — 磁盘/电池/蓝牙、应用用量采样与菜单栏指示宽度。
- [TextTools](TextTools/) — 编码/加密/JWT/JSON/时间戳、密钥库与工具箱交互。
- [Todo](Todo/) — 提醒调度、历史日期分组、Apple 提醒事项同步。
- [Updates](Updates/) — 版本解析、GitHub Releases 拉取、增量日志合并与 6 小时检查调度。
- [Widgets](Widgets/) — 电池与额度小组件快照的 Codable 往返。
- [WorkBuddyAccounts](WorkBuddyAccounts/) — 模型配置写入、设备码登录、额度与每日签到。
[返回 Tests](../README.md)
