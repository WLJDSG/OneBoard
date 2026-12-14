# OneBoard.App/Modules

OneBoard Windows 端 12 个通用插件核心业务模块目录（按 `hot` / `lazy` / `isolatedProcess` 分级，严格剔除 5 个纯 macOS 模块）。

## 子目录

- `Clipboard/`：`hot` 级事件驱动剪贴板历史监听、去重、大对象落盘与 FTS5 检索。
- `Launcher/`：`hot` 级居中命令面板检索与动作分发（不做全屏启动台）。
- `Screenshot/`：`hot` 级物理像素区域截图归一化、标注撤销栈与零拷贝 OCR 租约。
- `FileStaging/`：`lazy` 级屏幕左/右边缘磁吸文件暂存抽屉服务（不做顶部刘海灵动岛）。
- `TextTools/`：`lazy` 级文本工具箱适配器（核心算法委托 `CoreRust`）。
- `AiHub/`：`isolatedProcess` 级 `oneboard-proxy` 独立代理进程启停与本地推理端点管理。
- `NetworkCapture/`：`isolatedProcess` 级纯 Rust `oneboard-capture` 抓包引擎控制器、DPAPI 证书生命周期与系统代理租约守护。
- `LocalIntelligence/`：`isolatedProcess` 级 CUDA→Vulkan→CPU 推理策略、屏幕记忆差量去重与 `oneboard-indexer` 调度。
- `SystemStatus/`：`lazy` 级本机内存/网速与 TCP 端口急救箱（不做 Apple 多设备电量）。
- `TodoCalendar/`：`lazy` 级本地 SQLite 待办、农历与 ICS 订阅解析（不做 Apple 提醒/日历/iCloud 同步）。
- `Gateway/`：`lazy` 级网卡网关与 DNS 方案切换与防注入校验。
- `ThemeStudio/`：`lazy` 级主题 Token 校验与 `.obtheme.zip` 打包解包。
