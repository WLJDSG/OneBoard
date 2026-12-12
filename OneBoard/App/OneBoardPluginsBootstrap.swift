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
            ScreenMemoryClipboardPlugin.self,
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
                id: OneBoardPluginID.launcher,
                displayName: L10n.tr("启动器"),
                summary: L10n.tr("快捷搜索、全屏启动台与全局快捷键微内核"),
                category: .core,
                systemImage: "square.grid.3x3.fill",
                isCore: true
            )
        )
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

        // MARK: - 日常工具（官方内置，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.clipboard,
                displayName: L10n.tr("剪贴板"),
                summary: L10n.tr("历史记录、置顶收藏、模板与快速粘贴"),
                category: .dailyTools,
                systemImage: "doc.on.clipboard.fill"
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
                summary: L10n.tr("区域/窗口截图、标注、贴图与截图历史"),
                category: .dailyTools,
                systemImage: "camera.viewfinder"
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
                summary: L10n.tr("选区屏幕录制、GIF/MP4 导出与回看"),
                category: .dailyTools,
                systemImage: "record.circle"
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.textTools,
                displayName: L10n.tr("翻译与识图"),
                summary: L10n.tr("划词翻译、OCR 文字识别与开发文本工具箱"),
                category: .dailyTools,
                systemImage: "character.bubble.fill"
            )
        )
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.todo,
                displayName: L10n.tr("待办"),
                summary: L10n.tr("待办事项、到期提醒与 Apple 提醒事项同步"),
                category: .dailyTools,
                systemImage: "checklist"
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
                systemImage: "calendar"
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
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.fileStaging,
                displayName: L10n.tr("文件暂存"),
                summary: L10n.tr("拖拽暂存架、批处理与访达右键快捷菜单"),
                category: .dailyTools,
                systemImage: "tray.full.fill"
            ),
            onEnable: {
                DragDetector.shared.start()
                _ = FileStagingViewModel.shared
            },
            onDisable: { DragDetector.shared.stop() }
        )

        // MARK: - 系统增强（官方内置，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.mouseScrolling,
                displayName: L10n.tr("鼠标滚动"),
                summary: L10n.tr("外接鼠标平滑滚动、方向反转与手感曲线"),
                category: .systemEnhancement,
                systemImage: "computermouse.fill"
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
                systemImage: "network"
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
                systemImage: "trash.circle.fill"
            ),
            onEnable: { AppTrashSentinel.shared.start() },
            onDisable: { AppTrashSentinel.shared.stop() }
        )

        // MARK: - AI 中心（官方内置，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.aiModels,
                displayName: L10n.tr("Agent 客户端"),
                summary: L10n.tr("本地协议代理与多客户端模型配置切换"),
                category: .aiHub,
                systemImage: "sparkles.rectangle.stack.fill"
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
                id: OneBoardPluginID.aiAccounts,
                displayName: L10n.tr("供应商"),
                summary: L10n.tr("统一管理各厂商官方账号、API Key 与实时额度"),
                category: .aiHub,
                systemImage: "square.stack.3d.up.fill"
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
                id: OneBoardPluginID.localIntelligence,
                displayName: L10n.tr("本地知识库"),
                summary: L10n.tr("回想画面检索、全盘文件索引、网页归档与本机问答"),
                category: .aiHub,
                systemImage: "books.vertical.fill"
            ),
            onEnable: {
                ScreenMemoryCaptureScheduler.shared.startIfPermitted()
                IdleIntelligenceScheduler.shared.start()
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

        // MARK: - 开发与抓包（官方内置，可开关与卸载）
        registry.registerDescriptor(
            OneBoardPluginDescriptor(
                id: OneBoardPluginID.networkCapture,
                displayName: L10n.tr("网络抓包"),
                summary: L10n.tr("HTTP/HTTPS 实时抓包、断点调试与 Mock 工作台"),
                category: .developer,
                systemImage: "waveform.path.ecg"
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

private enum ScreenMemoryClipboardPlugin: OneBoardFeaturePlugin {
    static let pluginID = OneBoardPluginID.screenMemoryClipboard
    static let displayName = "剪贴板至屏幕记忆事件订阅"

    static var descriptor: OneBoardPluginDescriptor {
        OneBoardPluginDescriptor(
            id: pluginID,
            displayName: L10n.tr("记住剪贴板"),
            category: .aiHub,
            systemImage: "brain.head.profile",
            isCore: false
        )
    }

    @MainActor
    static func configure(registry: FeaturePluginRegistry) {
        registry.subscribe(ClipboardEntryCapturedEvent.self) { event in
            Task { @MainActor in
                ScreenMemoryClipboardBridge.record(
                    text: event.text,
                    sourceAppBundleID: event.sourceAppBundleID,
                    createdAt: event.createdAt
                )
            }
        }
        registry.subscribe(ClipboardImageOCRCompletedEvent.self) { event in
            Task { @MainActor in
                ScreenMemoryClipboardBridge.recordImageOCR(
                    ocrText: event.ocrText,
                    sourceAppBundleID: event.sourceAppBundleID
                )
            }
        }
    }
}
