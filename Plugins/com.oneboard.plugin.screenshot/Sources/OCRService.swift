import AppKit
import Vision

/// OCR 服务协议
protocol OCRServiceProtocol {
    func recognizeText(in image: NSImage, language: String) async throws -> String
}

/// Apple Vision OCR 实现（默认，离线免费）
final class AppleVisionOCRService: OCRServiceProtocol {
    func recognizeText(in image: NSImage, language: String) async throws -> String {
        guard let cgImage = Self.makeCGImage(from: image) else {
            throw OCRServiceError.invalidImage
        }

        return try Self.recognizeLines(in: cgImage, language: language)
            .map(\.string).joined(separator: "\n")
    }

    static func recognizeLines(in cgImage: CGImage, language: String,
                               level: VNRequestTextRecognitionLevel = .accurate) throws -> [VNRecognizedText] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.recognitionLanguages = Self.preferredLanguages(primary: language, request: request)
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.01

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        return (request.results ?? []).compactMap { $0.topCandidates(1).first }
    }

    private static func makeCGImage(from image: NSImage) -> CGImage? {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cgImage
        }
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            return nil
        }
        return bitmap.cgImage
    }

    private static func preferredLanguages(primary: String, request: VNRecognizeTextRequest) -> [String] {
        let fallbacks = [primary, "zh-Hans", "zh-Hant", "en-US", "en"]
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let usable = fallbacks.filter { supported.contains($0) }
        return usable.isEmpty ? [primary] : Array(NSOrderedSet(array: usable)) as? [String] ?? [primary]
    }
}

/// 第三方 OCR 服务（通过宿主 AI 桥接调用已配置的多模态模型）
final class ThirdPartyOCRService: OCRServiceProtocol {
    func recognizeText(in image: NSImage, language: String) async throws -> String {
        guard let raw = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrAIProviderID),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw OCRServiceError.recognitionFailed("请先选择 AI 模型")
        }
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else {
            throw OCRServiceError.invalidImage
        }
        let prompt = "Recognize all visible text in this image, prioritizing language \(language). Preserve reading order and line breaks. Return only the recognized text."
        let attachmentsPayload: [[String: String]] = [[
            "name": "ocr.jpg",
            "mimeType": "image/jpeg",
            "dataBase64": jpeg.base64EncodedString(),
        ]]
        let attachmentsJSON = (try? JSONSerialization.data(withJSONObject: attachmentsPayload))
            .flatMap { String(data: $0, encoding: .utf8) }
        do {
            let text = try await PluginHostBridge.completeAIWithAttachments(
                selection: raw,
                prompt: prompt,
                attachmentsJSON: attachmentsJSON
            )
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw OCRServiceError.recognitionFailed("AI 服务未返回可用文字")
            }
            return trimmed
        } catch let error as OCRServiceError {
            throw error
        } catch {
            throw OCRServiceError.recognitionFailed(error.localizedDescription)
        }
    }
}

enum OCRServiceError: LocalizedError {
    case invalidImage
    case notImplemented
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "图片格式无效，无法识别"
        case .notImplemented:
            return "第三方 OCR 暂未配置"
        case .recognitionFailed(let message):
            return message
        }
    }
}

/// OCR 服务工厂
enum OCRServiceFactory {
    static func create() -> OCRServiceProtocol {
        let serviceType = UserDefaults.standard.string(forKey: Constants.UserDefaultsKeys.ocrServiceType) ?? "apple"
        switch serviceType {
        case "third_party":
            return ThirdPartyOCRService()
        default:
            return AppleVisionOCRService()
        }
    }
}
