import Foundation
import SwiftUI

/// 跨模块图片载荷：用于在宿主注入的 AI 服务钩子中传递标准图片数据，避免 `OneBoardCore` 依赖 `OneBoardTextTools`。
public struct AIImagePayload: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let data: Data
    public let mimeType: String
    public var dataURL: String { "data:\(mimeType);base64,\(data.base64EncodedString())" }

    public init(id: UUID, name: String, data: Data, mimeType: String) {
        self.id = id
        self.name = name
        self.data = data
        self.mimeType = mimeType
    }
}

public typealias AIImageAttachment = AIImagePayload

/// 跨模块轻量能力钩子：由宿主 `OneBoardKit` 在启动时注入具体实现，
/// 使独立业务 Target（如 `OneBoardTextTools`、`OneBoardNetworkCapture`、`OneBoardLocalIntelligence`）无需反向依赖 `AIModels` 或 `ScreenMemory`。
public enum OneBoardModuleHooks {
    nonisolated(unsafe) public static var configuredAIModelSelectionKey: String = "translation_ai_provider_id"

    @MainActor
    public static var modelPickerView: (Binding<String>) -> AnyView = { _ in
        AnyView(EmptyView())
    }

    @MainActor
    public static var isAISelectionAvailable: (String) -> Bool = { !$0.isEmpty }

    nonisolated(unsafe) public static var isBuiltInAISelectionTarget: @Sendable (String) -> Bool = { _ in false }

    nonisolated(unsafe) public static var completeWithTranslationService: @Sendable (
        _ providerID: UUID?,
        _ prompt: String,
        _ images: [AIImagePayload]
    ) async throws -> String = { _, _, _ in
        throw NSError(
            domain: "OneBoardModuleHooks",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "AI 服务未注册"]
        )
    }

    nonisolated(unsafe) public static var completeWithSelectionService: @Sendable (
        _ selection: String,
        _ prompt: String,
        _ images: [AIImagePayload],
        _ bypassProxy: Bool
    ) async throws -> String = { _, _, _, _ in
        throw NSError(
            domain: "OneBoardModuleHooks",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "AI 服务未注册"]
        )
    }

    nonisolated(unsafe) public static var completeWithCloudSelection: @Sendable (
        _ selection: String,
        _ prompt: String
    ) async throws -> String = { _, _ in
        throw NSError(
            domain: "OneBoardModuleHooks",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "云端 AI 服务未注册"]
        )
    }

    nonisolated(unsafe) public static var onSemanticEmbeddingModelChanged: @Sendable () async -> Void = {}

    nonisolated(unsafe) public static var migrateLegacySemanticEmbeddingModel: @Sendable () -> Void = {}

    @MainActor
    public static var hasAccessibilityPermission: () -> Bool = { false }

    @MainActor
    public static var promptAccessibilityPermission: () -> Void = {}

    nonisolated(unsafe) public static var hasFullDiskAccessPermission: @Sendable () -> Bool = { false }

    @MainActor
    public static var openFullDiskAccessSettings: () -> Void = {}

    nonisolated(unsafe) public static var readSelectedText: @Sendable () async -> String = { "" }
}
