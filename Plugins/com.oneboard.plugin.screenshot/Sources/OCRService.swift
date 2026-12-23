import AppKit
import Vision

/// OCR 服务协议
protocol OCRServiceProtocol {
    func recognizeText(in image: NSImage, language: String) async throws -> String
    func recognizeTextForTranslation(in image: NSImage, language: String) async throws -> String
}

extension OCRServiceProtocol {
    func recognizeTextForTranslation(in image: NSImage, language: String) async throws -> String {
        let raw = try await recognizeText(in: image, language: language)
        return OCRTextReflow.normalizeForTranslation(raw)
    }
}

/// 将 OCR 输出的软换行合并为自然段落，同时保留真正的段落与列表边界，避免翻译出现大量空行。
enum OCRTextReflow {
    static func normalizeForTranslation(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rawLines = normalized.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var paragraphs: [String] = []
        var current = ""

        func flushCurrent() {
            let trimmed = current.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { paragraphs.append(trimmed) }
            current = ""
        }

        for line in rawLines {
            if line.isEmpty {
                flushCurrent()
                continue
            }
            if current.isEmpty {
                current = line
                continue
            }
            if shouldBreakBefore(line) || shouldBreakAfter(current) {
                flushCurrent()
                current = line
            } else {
                current = joinSoftWrapped(current, line)
            }
        }
        flushCurrent()
        return paragraphs.joined(separator: "\n")
    }

    private static func shouldBreakBefore(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
            || line.hasPrefix("· ") || line.hasPrefix("#") || line.hasPrefix("> ") {
            return true
        }
        // Numbered list prefixes like "1. ", "2) ", "(1) "
        let trimmed = line.drop(while: { $0 == "(" })
        let digits = trimmed.prefix(while: { $0.isASCII && $0.isNumber })
        if !digits.isEmpty && digits.count <= 3 {
            let rest = trimmed.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") || rest.hasPrefix("、") {
                return true
            }
        }
        return false
    }

    private static func shouldBreakAfter(_ line: String) -> Bool {
        guard let last = line.last else { return false }
        return "。！？；：.!?;:".contains(last)
    }

    private static func joinSoftWrapped(_ prev: String, _ next: String) -> String {
        if prev.hasSuffix("-"), prev.count >= 2 {
            let idx = prev.index(prev.endIndex, offsetBy: -2)
            if let prevChar = prev[idx].unicodeScalars.first,
               let nextChar = next.unicodeScalars.first,
               prevChar.isASCII && CharacterSet.letters.contains(prevChar),
               nextChar.isASCII && CharacterSet.letters.contains(nextChar) {
                return String(prev.dropLast()) + next
            }
        }
        if let last = prev.unicodeScalars.last, let first = next.unicodeScalars.first {
            if isCJKScalar(last) || isCJKScalar(first) {
                return prev + next
            }
        }
        return prev + " " + next
    }

    private static func isCJKScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0x3000...0x303F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }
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

    func recognizeTextForTranslation(in image: NSImage, language: String) async throws -> String {
        guard let cgImage = Self.makeCGImage(from: image) else {
            throw OCRServiceError.invalidImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = Self.preferredLanguages(primary: language, request: request)
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.01

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let observations = (request.results ?? []).compactMap { obs -> (box: CGRect, text: String)? in
            guard let text = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !text.isEmpty else {
                return nil
            }
            return (obs.boundingBox, text)
        }
        guard !observations.isEmpty else { return "" }

        var lines: [String] = []
        for index in observations.indices {
            let current = observations[index]
            if index > 0 {
                let prev = observations[index - 1]
                let lineHeight = max(0.005, min(prev.box.height, current.box.height))
                // Vision boundingBox uses bottom-left origin; vertical gap above 0.75× line height marks a new paragraph.
                let gap = prev.box.minY - current.box.maxY
                if gap > lineHeight * 0.75 {
                    lines.append("")
                }
            }
            lines.append(current.text)
        }
        return OCRTextReflow.normalizeForTranslation(lines.joined(separator: "\n"))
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
