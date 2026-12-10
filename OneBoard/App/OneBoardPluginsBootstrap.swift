import Foundation
import OneBoardCore

/// 宿主微内核插件总装配入口：集中注册跨上下文钩子与领域事件订阅，替代模块间硬编码引用。
@MainActor
enum OneBoardPluginsBootstrap {
    static func registerAll() {
        FeaturePluginRegistry.shared.register([
            CoreAIHooksPlugin.self,
            ScreenMemoryClipboardPlugin.self,
        ])
    }
}

private enum CoreAIHooksPlugin: OneBoardFeaturePlugin {
    static let pluginID = "com.oneboard.plugin.ai-hooks"
    static let displayName = "AI 能力与语义模型装配"

    @MainActor
    static func configure(registry: FeaturePluginRegistry) {
        OneBoardModuleHooksBootstrap.registerAll()
    }
}

private enum ScreenMemoryClipboardPlugin: OneBoardFeaturePlugin {
    static let pluginID = "com.oneboard.plugin.screen-memory-clipboard"
    static let displayName = "剪贴板至屏幕记忆事件订阅"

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
