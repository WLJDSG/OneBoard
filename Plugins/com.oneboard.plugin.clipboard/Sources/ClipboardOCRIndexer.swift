import AppKit
import Foundation
import Vision

/// 剪贴板图片后台串行 OCR 索引器：单并发低优先级运行，不阻塞列表滚动与主线程。
actor ClipboardOCRIndexer {
    static let shared = ClipboardOCRIndexer()

    static let maxImageBytes = 15 * 1024 * 1024
    static let minPixelDimension = 32
    static let didUpdateOCRNotification = Notification.Name("com.oneboard.clipboard.didUpdateOCR")

    private let repository: ClipboardRepository
    private var queue: [(id: Int64, data: Data)] = []
    private var isProcessing = false

    init(repository: ClipboardRepository = ClipboardRepository()) {
        self.repository = repository
    }

    func enqueue(id: Int64, imageData: Data) {
        queue.append((id: id, data: imageData))
        guard !isProcessing else { return }
        isProcessing = true
        Task.detached(priority: .utility) { [weak self] in
            await self?.drainQueue()
        }
    }

    private func drainQueue() async {
        while !queue.isEmpty {
            let item = queue.removeFirst()
            await processSingle(id: item.id, data: item.data)
        }
        isProcessing = false
    }

    private func processSingle(id: Int64, data: Data) async {
        guard Self.shouldIndexImage(data: data) else {
            try? await repository.updateOCRResult(id: id, ocrText: nil, status: 2)
            return
        }

        let recognized = Self.recognizeText(in: data)
        let trimmed = recognized?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasText = !(trimmed ?? "").isEmpty
        do {
            try await repository.updateOCRResult(id: id, ocrText: hasText ? trimmed : nil, status: hasText ? 1 : 2)
            if hasText {
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: Self.didUpdateOCRNotification,
                        object: nil,
                        userInfo: ["entryID": id]
                    )
                }
            }
        } catch {
            AppLogger.clipboard.error("[ClipboardOCRIndexer] 回写 OCR 结果失败 id=\(id): \(error)")
        }
    }

    nonisolated static func shouldIndexImage(data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maxImageBytes else { return false }
        guard let image = NSImage(data: data),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return false
        }
        return cgImage.width >= minPixelDimension && cgImage.height >= minPixelDimension
    }

    nonisolated static func recognizeText(in data: Data) -> String? {
        guard let image = NSImage(data: data),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            return nil
        }
    }
}

/// 剪贴板图片卡片跨模块快捷联动入口（贴图 / 复制图中文字 / AI 解释报错）。
@MainActor
enum ClipboardImageQuickActions {
    static func copyOCRText(for entry: ClipboardEntry) {
        if let existing = entry.ocrText, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(existing, forType: .string)
            return
        }
        Task.detached(priority: .userInitiated) {
            let imageData = await ClipboardRepository().resolveData(for: entry)
            guard !imageData.isEmpty else { return }
            if let text = ClipboardOCRIndexer.recognizeText(in: imageData) {
                if let id = entry.id {
                    try? await ClipboardRepository().updateOCRResult(id: id, ocrText: text, status: 1)
                }
                await MainActor.run {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
        }
    }

    static func explainErrorWithAI(for entry: ClipboardEntry) {
        guard entry.isImage else { return }
        let imageData = ClipboardRepository().resolveDataSync(for: entry)
        guard !imageData.isEmpty else { return }
        if let data = try? JSONSerialization.data(withJSONObject: [
            "tool": "explainError",
            "autoRun": true,
            "imageBase64": imageData.base64EncodedString(),
        ] as [String: Any]),
           let json = String(data: data, encoding: .utf8) {
            Task { @MainActor in
                _ = PluginHostBridge.performPluginAction(pluginID: "com.oneboard.plugin.text-tools", action: "openTool", payloadJSON: json)
            }
        }
    }
}
