import AppKit
import Foundation
import OneBoardCore

/// 宿主微内核插件总装配入口：集中注册核心能力、内置可开关模块描述符、生命周期回调与外部插件加载。
@MainActor
enum OneBoardPluginsBootstrap {
    private static var pluginsChangeObserver: NSObjectProtocol?

    static func registerAll() {
        let registry = FeaturePluginRegistry.shared
        registry.register([
            CoreAIHooksPlugin.self,
        ])
        registerBuiltinModuleDescriptors(into: registry)
        installGlobalSyncObserver()
        InstalledPluginStore.shared.hostBridge = OneBoardPluginHostBridge(
            readClipboard: {
                NSPasteboard.general.string(forType: .string) ?? ""
            },
            writeClipboard: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            sendNotification: { title, body in
                AppLogger.app.info("[PluginNotify] \(title): \(body)")
            }
        )
        let isSafeMode = NSEvent.modifierFlags.contains(.option)
            || ProcessInfo.processInfo.arguments.contains("--safe-mode")
        InstalledPluginStore.shared.bootstrap(safeMode: isSafeMode)
    }

    private static func installGlobalSyncObserver() {
        guard pluginsChangeObserver == nil else { return }
        pluginsChangeObserver = NotificationCenter.default.addObserver(
            forName: .oneBoardPluginsDidChange,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                QuickLaunchBindings.register(forceScreenshotSync: true)
                MenuBarManager.shared.updateCalendarStatusItemVisibility()
                MenuBarManager.shared.updateMacStatusItemVisibility()
            }
        }
    }

    private static func registerBuiltinModuleDescriptors(into registry: FeaturePluginRegistry) {
        // MARK: - 微内核本体（不可关闭）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.updates,
                displayName: L10n.tr("软件更新"),
                summary: L10n.tr("应用版本检查与自动更新服务"),
                category: .core,
                systemImage: "arrow.down.circle.fill",
                isCore: true
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.cloudSync,
                displayName: L10n.tr("数据与备份"),
                summary: L10n.tr("本机存储管理与 iCloud 端到端加密备份"),
                category: .core,
                systemImage: "externaldrive.badge.icloud",
                isCore: true
            )
        )

        // MARK: - 日常工具（官方插件，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.clipboard,
                displayName: L10n.tr("剪贴板"),
                summary: L10n.tr("历史记录、置顶收藏、模板与快速粘贴"),
                category: .dailyTools,
                systemImage: "doc.on.clipboard.fill",
                systemPermissions: [
                    .init(kind: .accessibility, isRequired: false, reason: "自动粘贴到目标应用"),
                    .init(kind: .fullDiskAccess, isRequired: false, reason: "跨容器文件预览"),
                ]
            ),
            onEnable: {
                PasteboardMonitor.shared.start()
                Task { @MainActor in TopAcrylicClipboardWindowManager.shared.prewarm() }
            },
            onDisable: {
                PasteboardMonitor.shared.stop()
                MenuBarManager.shared.closeClipboardFloatingWindow()
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.screenshot,
                displayName: L10n.tr("截图"),
                summary: L10n.tr("区域/窗口截图、标注、贴图、长截图与截图历史"),
                category: .dailyTools,
                systemImage: "camera.viewfinder",
                systemPermissions: [
                    .init(kind: .screenRecording, isRequired: true, reason: "捕获屏幕与窗口画面"),
                ],
                optionalCapabilities: [.ocrService, .translationService]
            ),
            onEnable: {
                QuickLaunchBindings.register(forceScreenshotSync: true)
            },
            onDisable: {
                BasicInteractionHost.shared.stop(.screenshot)
                QuickLaunchBindings.register(forceScreenshotSync: true)
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.screenRecording,
                displayName: L10n.tr("录屏"),
                summary: L10n.tr("选区屏幕录制、系统音频、步骤生成与回看"),
                category: .dailyTools,
                systemImage: "record.circle",
                systemPermissions: [
                    .init(kind: .screenRecording, isRequired: true, reason: "录制屏幕画面与系统音频"),
                ]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.ocr,
                displayName: L10n.tr("文字识别 OCR"),
                summary: L10n.tr("快捷键框选识图、本地 Vision OCR 与截图提字"),
                category: .dailyTools,
                systemImage: "text.viewfinder",
                systemPermissions: [
                    .init(kind: .screenRecording, isRequired: false, reason: "快捷键框选识图"),
                ],
                providedCapabilities: [.ocrService],
                optionalCapabilities: [.aiCompletion]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.translation,
                displayName: L10n.tr("翻译"),
                summary: L10n.tr("划词翻译、独立翻译窗与截图翻译"),
                category: .dailyTools,
                systemImage: "character.bubble.fill",
                systemPermissions: [
                    .init(kind: .accessibility, isRequired: false, reason: "划词读取选中文本"),
                ],
                providedCapabilities: [.translationService],
                optionalCapabilities: [.aiCompletion, .ocrService]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.textTools,
                displayName: L10n.tr("文本与密码工具"),
                summary: L10n.tr("JSON、时间戳、编解码、JWT、密码运算与 AI 文本处理"),
                category: .dailyTools,
                systemImage: "wrench.and.screwdriver.fill",
                optionalCapabilities: [.aiCompletion]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.todo,
                displayName: L10n.tr("待办"),
                summary: L10n.tr("待办事项、到期提醒与 Apple 提醒事项同步"),
                category: .dailyTools,
                systemImage: "checklist",
                systemPermissions: [
                    .init(kind: .notifications, isRequired: false, reason: "待办到期提醒通知"),
                    .init(kind: .reminders, isRequired: false, reason: "同步系统提醒事项"),
                ],
                providedCapabilities: [.todoQuery]
            ),
            onEnable: {
                TodoServiceProvider.register()
                _ = TodoListViewModel.shared
                WidgetSnapshotPublisher.shared.startObservingWidgetTodoActions { todoID in
                    await TodoListViewModel.shared.toggleCompleteByID(todoID)
                }
                Task { @MainActor in
                    AppleRemindersSyncService.shared.startObserving {
                        await TodoListViewModel.shared.syncWithAppleReminders()
                    }
                    await TodoListViewModel.shared.syncWithAppleReminders()
                }
            },
            onDisable: {
                TodoReminderService.shared.cancelDisabledTodoReminders()
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.calendar,
                displayName: L10n.tr("日历"),
                summary: L10n.tr("菜单栏日历、倒数日与系统日历同步"),
                category: .dailyTools,
                systemImage: "calendar",
                systemPermissions: [
                    .init(kind: .calendar, isRequired: false, reason: "同步系统日历事件"),
                ],
                optionalCapabilities: [.todoQuery]
            ),
            onEnable: {
                Task { @MainActor in
                    AppleCalendarSyncService.shared.startObserving()
                }
                MenuBarManager.shared.updateCalendarStatusItemVisibility()
            },
            onDisable: {
                MenuBarManager.shared.updateCalendarStatusItemVisibility()
            }
        )

        // MARK: - 系统增强（官方插件，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.fileStaging,
                displayName: L10n.tr("文件暂存"),
                summary: L10n.tr("顶部拖拽暂存架、批处理与快捷分享"),
                category: .systemEnhancement,
                systemImage: "tray.full.fill",
                systemPermissions: [
                    .init(kind: .fullDiskAccess, isRequired: false, reason: "访问受保护目录文件预览"),
                ]
            ),
            onEnable: {
                DragDetector.shared.start()
                _ = FileStagingViewModel.shared
            },
            onDisable: { DragDetector.shared.stop() }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.finderEnhancements,
                displayName: L10n.tr("访达增强"),
                summary: L10n.tr("访达右键新建文件、打开终端、复制路径与文件夹预览"),
                category: .systemEnhancement,
                systemImage: "contextualmenu.and.cursorarrow",
                systemPermissions: [
                    .init(kind: .finderExtension, isRequired: false, reason: "访达右键菜单扩展"),
                    .init(kind: .folderPreview, isRequired: false, reason: "空格预览文件夹内容"),
                ]
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.launcher,
                displayName: L10n.tr("启动器与手势"),
                summary: L10n.tr("全局命令面板、全屏启动台、拼音搜索与四指捏合"),
                category: .systemEnhancement,
                systemImage: "square.grid.3x3.fill",
                systemPermissions: [
                    .init(kind: .accessibility, isRequired: false, reason: "替代聚焦搜索与触控板手势"),
                ],
                providedCapabilities: [.launcherCommands]
            ),
            onEnable: {
                LauncherCoordinator.shared.applyPreferences()
            },
            onDisable: {
                LauncherCoordinator.shared.stop()
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.mouseScrolling,
                displayName: L10n.tr("鼠标滚动"),
                summary: L10n.tr("外接鼠标平滑滚动、方向反转与手感曲线"),
                category: .systemEnhancement,
                systemImage: "computermouse.fill",
                systemPermissions: [
                    .init(kind: .accessibility, isRequired: true, reason: "平滑接管外接鼠标滚轮事件"),
                ]
            ),
            onEnable: { MouseScrollService.shared.start() },
            onDisable: { MouseScrollService.shared.stop() }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.systemStatus,
                displayName: L10n.tr("Mac 状态"),
                summary: L10n.tr("菜单栏实时网速、CPU/内存与多设备电量"),
                category: .systemEnhancement,
                systemImage: "cpu.fill"
            ),
            onEnable: {
                DeviceBatteryMonitor.shared.start()
                MenuBarManager.shared.updateMacStatusItemVisibility()
            },
            onDisable: {
                DeviceBatteryMonitor.shared.stop()
                MenuBarManager.shared.updateMacStatusItemVisibility()
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.gateway,
                displayName: L10n.tr("网关"),
                summary: L10n.tr("一键切换多套网络网关与 DNS 配置"),
                category: .systemEnhancement,
                systemImage: "network",
                systemPermissions: [
                    .init(kind: .gatewayHelper, isRequired: true, reason: "免密切换系统网关与 DNS"),
                ]
            ),
            onEnable: { _ = GatewayProfileStore.shared.initializeDefaultsIfNeeded() },
            onDisable: { MenuBarManager.shared.closeGatewaySwitcherPanel() }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.appUninstaller,
                displayName: L10n.tr("应用卸载残留清理"),
                summary: L10n.tr("监听移入废纸篓的应用并清理关联残留文件"),
                category: .systemEnhancement,
                systemImage: "trash.circle.fill",
                systemPermissions: [
                    .init(kind: .appManagement, isRequired: false, reason: "彻底清理第三方应用与权限"),
                    .init(kind: .fullDiskAccess, isRequired: false, reason: "扫描应用关联残留文件"),
                ]
            ),
            onEnable: { AppTrashSentinel.shared.start() },
            onDisable: { AppTrashSentinel.shared.stop() }
        )

        // MARK: - AI 中心（官方插件，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.aiAccounts,
                displayName: L10n.tr("AI 供应商"),
                summary: L10n.tr("统一管理各厂商官方账号、API Key 与实时额度"),
                category: .aiHub,
                systemImage: "square.stack.3d.up.fill",
                providedCapabilities: [.aiCompletion]
            ),
            onEnable: {
                Task { @MainActor in
                    _ = CodexAccountViewModel.shared
                    _ = GeminiAccountViewModel.shared
                    _ = WorkBuddyAccountViewModel.shared
                    _ = DeepSeekAccountViewModel.shared
                    WidgetSnapshotPublisher.shared.publishQuotas()
                }
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.aiModels,
                displayName: L10n.tr("Agent 客户端"),
                summary: L10n.tr("本地协议代理与多客户端模型配置切换"),
                category: .aiHub,
                systemImage: "sparkles.rectangle.stack.fill",
                requiredPluginIDs: [OneBoardPluginID.aiAccounts],
                optionalCapabilities: [.aiCompletion]
            ),
            onEnable: {
                Task { @MainActor in AIModelSwitcherViewModel.shared.resumeProxyIfNeeded() }
            },
            onDisable: {
                Task.detached(priority: .userInitiated) {
                    AIProxyCoordinator.shared.stop()
                }
            }
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.localIntelligence,
                displayName: L10n.tr("本地知识库"),
                summary: L10n.tr("回想画面检索、全盘文件索引、网页归档与本机问答"),
                category: .aiHub,
                systemImage: "books.vertical.fill",
                systemPermissions: [
                    .init(kind: .screenRecording, isRequired: false, reason: "回想画面低功耗采集"),
                    .init(kind: .automation, isRequired: false, reason: "一键归档当前浏览器网页"),
                    .init(kind: .fullDiskAccess, isRequired: false, reason: "索引全盘与受保护目录文档"),
                ],
                providedCapabilities: [.aiCompletion]
            ),
            onEnable: {
                ScreenMemoryCaptureScheduler.shared.startIfPermitted()
                IdleIntelligenceScheduler.shared.start()
                registry.subscribe(for: OneBoardPluginID.localIntelligence, ClipboardEntryCapturedEvent.self) { event in
                    Task { @MainActor in
                        ScreenMemoryClipboardBridge.record(
                            text: event.text,
                            sourceAppBundleID: event.sourceAppBundleID,
                            createdAt: event.createdAt
                        )
                    }
                }
                registry.subscribe(for: OneBoardPluginID.localIntelligence, ClipboardImageOCRCompletedEvent.self) { event in
                    Task { @MainActor in
                        ScreenMemoryClipboardBridge.recordImageOCR(
                            ocrText: event.ocrText,
                            sourceAppBundleID: event.sourceAppBundleID
                        )
                    }
                }
                Task { @MainActor in
                    guard IntelligenceBackendRouter.shared.mode != .cloudAI else { return }
                    await IntelligenceBackendRouter.shared.refreshLocalServiceStatus()
                }
            },
            onDisable: {
                ScreenMemoryCaptureScheduler.shared.stop()
                IdleIntelligenceScheduler.shared.stop()
            }
        )

        // MARK: - 开发与抓包（官方插件，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.networkCapture,
                displayName: L10n.tr("网络抓包"),
                summary: L10n.tr("HTTP/HTTPS 实时抓包、断点调试与 Mock 工作台"),
                category: .developer,
                systemImage: "waveform.path.ecg",
                optionalCapabilities: [.aiCompletion]
            )
        )
    }
}

private enum CoreAIHooksPlugin: OneBoardFeaturePlugin {
    static let pluginID = OneBoardPluginID.coreAIHooks
    static let displayName = "AI 能力与语义模型装配"

    static var descriptor: OneBoardPluginDescriptor {
        OneBoardPluginDescriptor(
            id: pluginID,
            displayName: displayName,
            category: .core,
            systemImage: "cpu",
            isCore: true
        )
    }

    @MainActor
    static func configure(registry: FeaturePluginRegistry) {
        OneBoardModuleHooksBootstrap.registerAll()
    }
}
