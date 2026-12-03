# Tests · CrossModule
跨模块回归与渲染验收：含跨模块交互套件及截图、日历、账号、工具箱的渲染快照；新测试应优先放入对应模块目录，只有确实跨模块才留在这里。
## 文件
- [ClipboardIslandAndHistoryTests.swift](ClipboardIslandAndHistoryTests.swift) — 截图历史追加与旧 JSON、顶部剪贴板 Hanging 指标有界且非均匀、灵动岛上下文优先级/番茄钟、录屏默认 R 键迁移。
- [HistoryRetentionAndNotchTests.swift](HistoryRetentionAndNotchTests.swift) — 截图历史保留天数/数量与无损 PNG、快速启动工具分类全量、刘海安全区与番茄钟激活态。
- [SearchFilterAndThumbnailTests.swift](SearchFilterAndThumbnailTests.swift) — 拼音首字母搜索、顶部剪贴板链接/文件过滤、截图历史缩略图同步缓存、Option 长按绑定时面板不关闭。
- [RecordingAnnotationAndHitTests.swift](RecordingAnnotationAndHitTests.swift) — 录屏标注绘制/撤销/隐藏/文字提交、窗口候选命中与驼峰首字母。
- [QuickLaunchAndProviderIntegrationTests.swift](QuickLaunchAndProviderIntegrationTests.swift) — 窗口即时命中、快速启动旧默认解绑/展示、Codex 文本桥、截图历史录制副本、供应商与客户端命名、内置 AI 选择与快捷模型回退。
- [ExperienceRenderTests.swift](ExperienceRenderTests.swift) — 减少动态效果、标注预览裁剪、日历/状态背景不透明；按环境变量渲染暂存/文本马赛克、变更视图、账号授权与加密工作台。
- [FeaturePanelRenderTests.swift](FeaturePanelRenderTests.swift) — 按 ONEBOARD_RENDER_DIRECTORY 渲染加密/外观页与各功能面板。
- [InterfaceRefinementTests.swift](InterfaceRefinementTests.swift) — 额度窗口小时/天标签、日历编辑期间保持展开、外观系统/显式覆盖、跨月与闰日保留截止时间、待办自动收起、按需渲染。
- [ManualCaptureAndFolderSyncTests.swift](ManualCaptureAndFolderSyncTests.swift) — 长截图引导角标、稀疏/变速滚动识别与重叠追加、加密文件夹往返与错误密钥、剪贴板分类。
- [ScrollAndPanelLayoutTests.swift](ScrollAndPanelLayoutTests.swift) — 加密参数区无外层滚动容器、翻译按钮靠近底部且无遮挡错误。
- [TodoOAuthAndMaskRegressionTests.swift](TodoOAuthAndMaskRegressionTests.swift) — 待办编号删除/重排/撤销/点击编辑、OAuth state/PKCE 与官方目录、马赛克原色、悬停跟踪、Claude 切换、遮罩跨屏、文件夹书签持久化。
- [QuickLaunchModifierAndSecureInputTests.swift](QuickLaunchModifierAndSecureInputTests.swift) — 速启触发修饰键预设映射、切键保留绑定、应用内安全输入本地匹配、CloudSync 同步与安全输入提示文案校验。
[返回 Tests](../README.md)
