import Foundation
import ScreenCaptureKit

// Inference is deliberately unavailable. Both plugin entry points share the same two fixture actors.
// Loading counters distinguish duplicate requests, reuse and release without ever downloading a model.
public actor LocalMLXLLMRunner {
    public static let shared = LocalMLXLLMRunner()
    private(set) var releases = 0
    public func generate(prompt: String, instructions: String? = nil, modelDirectory: URL,
                         folderName: String, maxTokens: Int = 512, temperature: Float = 0.15) async throws -> String {
        throw Failure("MISSING_MODEL")
    }
    public func unload() { releases += 1 }
}

public actor ScreenMemorySemanticEmbedder {
    public nonisolated static let shared = ScreenMemorySemanticEmbedder()
    public nonisolated static var modelTag: String { LocalEmbeddingModelOption.current.modelTag }
    public nonisolated static var embeddingDim: Int { LocalEmbeddingModelOption.current.embeddingDim }
    public nonisolated static var modelDirectoryURL: URL { AppStoragePaths.localModelsDir }
    public nonisolated static func migrateLegacyModelIfNeeded() {}
    public nonisolated static var isModelPresent: Bool { false }
    public nonisolated var isAvailable: Bool { false }
    private(set) var releases = 0
    public func unload() { releases += 1 }
    public func reloadForActiveModelChange() { unload() }
    public func embed(_ text: String) async -> [Float]? { nil }
    public func embedQuery(_ text: String) async -> [Float]? { nil }
    public func embedBatch(_ texts: [String]) async -> [[Float]?] { texts.map { _ in nil } }
    public func ensureModelInstalled() async -> Bool { false }
}

enum IntelligenceDevice {
    static let session = URLSession(configuration: FixtureHTTP.configuration)
    static var hasInputPermission: Bool { false }
    static func content() async throws -> SCShareableContent { throw Failure("NO_SCREEN") }
    static func image() async throws -> CGImage { throw Failure("NO_SCREEN") }

    static func extract(html: String) async throws -> WebArchiveService.ExtractedContent {
        try Task.checkCancellation()
        guard html.hasPrefix("<p>"), html.hasSuffix("</p>") else { throw Failure("NO_PAGE") }
        let body = String(html.dropFirst(3).dropLast(4))
        return .init(title: "Fixture", author: "offline", publishedAt: "", excerpt: "",
                     markdown: body, textLength: body.count, images: [])
    }
}

final class MemoryHost: FixtureHost {
    var permission = false
    override func hasScreenRecordingPermission() -> Bool { permission }
    @MainActor var replies = [String]()
    @MainActor @objc func performPluginAction(pluginID: String, action: String, payloadJSON: String?) -> String? {
        guard action == "receivePaletteResults" else { return nil }
        guard pluginID == "com.oneboard.plugin.launcher", let payloadJSON, replies.count < 4 else {
            fatalError("INVALID_RECIPIENT")
        }
        replies.append(payloadJSON)
        return "{}"
    }
}
