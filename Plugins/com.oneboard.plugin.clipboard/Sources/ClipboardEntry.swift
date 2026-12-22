import AppKit
import UniformTypeIdentifiers

/// 剪贴板历史条目模型
struct ClipboardEntry: Codable, Identifiable {
    var id: Int64?
    var contentType: String          // "text" / "rtf" / "html" / "image" / "fileURL"
    var plainText: String?           // 纯文本缓存，用于搜索和预览
    var data: Data                   // 原始剪贴板数据
    var sourceAppBundleId: String?   // 来源应用 Bundle ID
    var isPinned: Bool
    var createdAt: Date
    var ocrText: String?             // 图片后台 OCR 识别文本缓存
    var ocrStatus: Int               // 0=待处理/不适用, 1=已完成, 2=无文字/跳过/失败

    // MARK: - Computed Properties

    var copiedFileURL: URL? {
        guard contentTypeEnum == .fileURL, let raw = String(data: data, encoding: .utf8) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("file://") ? URL(string: value) : URL(fileURLWithPath: value)
    }

    var fileType: UTType? {
        guard let url = copiedFileURL else { return nil }
        return UTType(filenameExtension: url.pathExtension)
    }

    var fileSymbol: String {
        guard let type = fileType else { return "doc" }
        if type.conforms(to: .movie) { return "film" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        return "doc.text"
    }

    var contentTypeEnum: PasteboardTypeMapper.ContentType? {
        PasteboardTypeMapper.ContentType(rawValue: contentType)
    }

    /// 供搜索与命令面板使用的统一文本（优先纯文本，图片回退 OCR 文本）
    var searchableText: String? {
        if let text = plainText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        if let ocr = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
            return ocr
        }
        return nil
    }

    /// 预览文本（截取前 100 个字符）
    var previewText: String {
        if let url = copiedFileURL { return url.lastPathComponent }
        if let text = searchableText {
            let trimmed = String(text.prefix(100)).replacingOccurrences(of: "\n", with: " ")
            return String(trimmed.prefix(100))
        }
        return contentTypeEnum?.displayName ?? "未知内容"
    }

    /// 是否为图片类型
    var isImage: Bool {
        contentType == "image"
    }

    /// 从图片数据创建 NSImage
    var nsImage: NSImage? {
        guard isImage else { return nil }
        return NSImage(data: data)
    }

    // MARK: - Initialization

    init(
        id: Int64? = nil,
        contentType: String,
        plainText: String? = nil,
        data: Data,
        sourceAppBundleId: String? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        ocrText: String? = nil,
        ocrStatus: Int = 0
    ) {
        self.id = id
        self.contentType = contentType
        self.plainText = plainText
        self.data = data
        self.sourceAppBundleId = sourceAppBundleId
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.ocrText = ocrText
        self.ocrStatus = ocrStatus
    }
}
