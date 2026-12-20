# script/tests · 脚本测试

统一存放脚本层的 Swift 检查程序与 Python 回归驱动；Swift 检查由对应的 Python 脚本编译后运行，只使用回环或临时目录，不修改用户真实配置。

## 应用与构建回归

- [store_module_loading.swift](store_module_loading.swift) 在独立强化运行时进程中加载商店包内模块并核对入口类及生命周期方法，不创建插件实例。
- [channel_plugin_scenarios.swift](channel_plugin_scenarios.swift) 由双渠道检查编译运行，检查合成屏幕、滚轮旁路、窗口隐私策略和钥匙串命名空间，不采集真实画面或读写密钥。
- [remote_preflight.py](remote_preflight.py) 只读检查指定远控源码目录的选屏、输入依赖和嵌套打包线索。

- [file_staging_drag.swift](file_staging_drag.swift) 与文件暂存插件、SDK 和 SQLite 封装共同编译，检查刘海步数与状态恢复、横向滚动列表中拖出区域、移除按钮的独立命中和文件 URL。
- [step_guide_export.swift](step_guide_export.swift) 与截图插件和 SDK 共同编译，检查有无刘海的状态条布局、空闲状态、重复停止及合成步骤的 Markdown 图片和 PDF 页数。
- [screenshot_overlay_focus.swift](screenshot_overlay_focus.swift) 是截图交互检查入口。与插件 SDK、截图插件源码及以下三份检查一同编译，在图形会话中测试双屏焦点、边角指针、受保护窗口跳过、选区快捷键、长截图入口、PNG 保存重名、重绘和取消。
- [screenshot_inline_ocr.swift](screenshot_inline_ocr.swift) 用合成文字和独立剪贴板测试原位选字、复制、退出、标注保留和再次置顶。
- [screenshot_pin_edit.swift](screenshot_pin_edit.swift) 检查贴图菜单、阴影、裁剪边界、像素比例、标注偏移和取消恢复。
- [screenshot_annotations.swift](screenshot_annotations.swift) 在屏外画布检查红框、文字和框选标注的移动、八向缩放、样式调整、改字与撤销，并校验跨工具重选、邻近线条命中、椭圆缩放与空心区域、线段端点、逐字与输入法组合光标、编号顺序和 1×/2× 导出打码边界。
- [benchmark_screenshot_history.py](benchmark_screenshot_history.py) 在图形会话离屏打开 100 条合成截图的历史面板，测量首开、重开和首批缩略图就绪时间。默认运行工作树，可用 --baseline 指定对比提交。

- [translation_panel_regression.swift](translation_panel_regression.swift) 与插件 SDK 和截图插件源码共同编译，检查 Apple 翻译方向及已安装的本地模型。

- [benchmark_host.py](benchmark_host.py) 对正在运行的安装版主进程采样，默认 150 秒，分别报告单核 CPU、RSS 和物理内存。
- [test_semantic_embedding.py](test_semantic_embedding.py) 运行独立 Release 插件和本机已安装的语义模型，检查单句、混合批次、查询与卸载。可用 `--baseline <旧版动态库目录>` 对比向量和排序，`--idle` 校验空闲释放。
- [test_capture_scheduler.py](test_capture_scheduler.py) 用合成位图和临时目录检查同日与跨日写入预算、采集停启和识别队列顺序、满载与异常恢复。
- [test_index_progress.py](test_index_progress.py) 在合成 SQLite 空库和大表上核对七项进度统计、联合索引覆盖、迁移幂等性与 CPU 开销。
- [test_screen_memory_status.py](test_screen_memory_status.py) 用合成快照检查回想状态行的中英文百分比、搜索命中数和索引完成后隐藏进度。
- [test_screen_memory_overlap.py](test_screen_memory_overlap.py) 比较 20 帧窗口的去重决策、阈值边界和 CPU 时间。`--baseline` 可指定旧版 ScreenMemoryTextIndex.swift。
- [test_file_image_worker.py](test_file_image_worker.py) 用合成图校验图片分类、中英文屏幕帧与空白帧识别、进程复用、空闲退出和超时恢复，`--benchmark` 对比宿主与助手的合计 CPU 和物理内存。
- [test_file_index_events.py](test_file_index_events.py) 用临时目录和真实 FSEvents 检查慢扫描期间保存、范围切换、重复事件合并、删除保护及队列溢出补扫。
- [test_file_index_pass.py](test_file_index_pass.py) 用临时本机与模拟网络目录、内存存储检查实际扫描循环、图文配额、未变文件跳过和离线重试。支持 `--benchmark`、`--baseline-dir <旧版仓库根目录或插件目录>` 和 `--paced`，`--deep` 检查多层路径规则、超深回退及嵌套根。
- [test_file_index_scan.py](test_file_index_scan.py) 在合成目录验证文件候选、排序、排除规则、自选范围、扫描时间预算和文件重试，支持 `--benchmark`、`--baseline <提交>` 对比。`--watcher` 模拟慢扫描和连续请求。插件 Release 构建后使用 `--store` 额外验证版本冲突、分块统计、批量清理和离线目录保留。
- [benchmark_quick_launch.py](benchmark_quick_launch.py) 对照快捷键搜索结果与普通按键转发行为，记录计算时间、CPU 和 P95。
- [test_office_index.py](test_office_index.py) 检查大输出管道、超时和乱序 PPTX 页面的完整提取。
- [test_launcher_knowledge.py](test_launcher_knowledge.py) 编译并运行 [launcher_knowledge_regression.swift](launcher_knowledge_regression.swift)，覆盖全局搜索请求取消、同词过期回调、旧版知识库兼容、标签页搜索排序、鼠标翻页、单格让位预览、图标批量移动和合并、长段落问答证据截取及回答标题清理。

- [antigravity_accounts_regression.swift](antigravity_accounts_regression.swift) — 验证 Antigravity 隔离账号切换不回退、手动刷新覆盖全部账号、后台刷新去重与子进程树解析
- [folder_activation.swift](folder_activation.swift) — 离屏检查文件夹预览激活请求，初始/导航/重载不抢占键盘
- [folder_key_equivalent.swift](folder_key_equivalent.swift) — 检查预览优先消费 Command/Space 等键，未命中才交还宿主
- [folder_preview.swift](folder_preview.swift) — 目录枚举、排序、隐藏项、包/链接、权限拒绝、导航与关闭取消
- [folder_thumbnail.swift](folder_thumbnail.swift) — 表头与滚动恢复、缩略图并发/取消、失败回退与 LRU 缓存
- [navigation_accessibility.swift](navigation_accessibility.swift) — 通过辅助功能树检查设置窗口导航按钮
- [settings_cold_start.swift](settings_cold_start.swift) — 校验打包资源与 KeyboardShortcuts 本地化后冷启动设置
- [test_ai_usage_proxy.py](test_ai_usage_proxy.py) — 用本地假上游验证代理的非流式与流式 Token 事件
- [test_antigravity_accounts.py](test_antigravity_accounts.py) — 在隔离临时目录编译并运行 Antigravity 账号切换与额度刷新回归检查
- [test_bundle_resources.py](test_bundle_resources.py) — 测试 `bundle_resources.py` 的资源搬迁、排除测试包与校验
- [test_folder_activation.py](test_folder_activation.py) — 编译并运行文件夹预览激活检查
- [test_folder_key_equivalent.py](test_folder_key_equivalent.py) — 编译并运行命令等价检查
- [test_folder_preview.py](test_folder_preview.py) — 编译目录与缩略图检查，并验证扩展 Info.plist 与沙盒声明
- [test_menu_bar_config_repair.py](test_menu_bar_config_repair.py) — 覆盖只修复本应用记录、尊重用户拒绝、幂等与异常格式拒绝
- [test_navigation_accessibility.py](test_navigation_accessibility.py) — 生成临时 App 并驱动 AX 导航检查（`--live`，需图形会话）
- [test_proxy_parent_exit.py](test_proxy_parent_exit.py) — 验证父进程退出后代理自动释放端口
- [test_release_changelog.py](test_release_changelog.py) — 测试 `extract_changelog.py` 的版本段落提取与异常校验
- [test_releases_manifest.py](test_releases_manifest.py) — 测试 `build_releases_manifest.py` 的静态清单生成与历史合并
- [test_settings_cold_start.py](test_settings_cold_start.py) — 构建临时 App 并运行设置冷启动检查

## 鼠标滚轮真实视口回归

- [mouse_scroll_fixture.py](mouse_scroll_fixture.py) — 滚轮验证共用的运行时桩与夹具
- [check_mouse_scroll_async.py](check_mouse_scroll_async.py) — 跨进程目标校验的异步行为
- [check_mouse_scroll_cadence.py](check_mouse_scroll_cadence.py) — 持续滚轮输入节奏与真实 `NSScrollView`
- [check_mouse_scroll_delivery.py](check_mouse_scroll_delivery.py) — 滚轮事件投递到真实 AppKit 窗口
- [check_mouse_scroll_nonblocking.py](check_mouse_scroll_nonblocking.py) — 慢 AX 回复下滚轮拦截不阻塞
- [check_mouse_scroll_pointer.py](check_mouse_scroll_pointer.py) — 平滑尾帧期间的指针移动
- [check_mouse_scroll_regions.py](check_mouse_scroll_regions.py) — 同一窗口多个滚动视图间的尾帧隔离

## 网络抓包运行时回归

- [test_capture_bandwidth.py](test_capture_bandwidth.py) — 回环带宽中继的字节保真
- [test_capture_guardian.py](test_capture_guardian.py) — 代理租约恢复（假 `networksetup`）
- [test_capture_runtime.py](test_capture_runtime.py) — 真实 mitmdump 回环夹具

[返回脚本入口](../README.md) · [工程结构](../../OneBoard/README.md)

- [file_archive_roundtrip.py](file_archive_roundtrip.py) 以构建后的 FileProcessing.bundle 为参数，验证常见归档往返、分卷加密、目录预览、选择提取、路径限制与命名冲突。
- [file_processing_regression.swift](file_processing_regression.swift) 与文件处理插件源码、共享 SDK、视频导出和资源调度共同编译，传入含音轨的短视频，验证图片转换、隐私清理、PDF、视频和副本保存。
