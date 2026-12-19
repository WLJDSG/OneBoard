# script/tests · 脚本测试

统一存放脚本层的 Swift 检查程序与 Python 回归驱动；Swift 检查由对应的 Python 脚本编译后运行，只使用回环或临时目录，不修改用户真实配置。

## 应用与构建回归

- [translation_panel_regression.swift](translation_panel_regression.swift) 与插件 SDK 和截图插件源码共同编译，检查 Apple 翻译方向及已安装的本地模型。

- [test_office_index.py](test_office_index.py) 检查大输出管道、超时和乱序 PPTX 页面的完整提取。
- [test_launcher_knowledge.py](test_launcher_knowledge.py) 编译并运行 [launcher_knowledge_regression.swift](launcher_knowledge_regression.swift)，覆盖鼠标翻页、单格让位预览、图标批量移动和合并、长段落问答证据截取及回答标题清理。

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
