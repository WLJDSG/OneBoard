import AppKit
import ImageIO
import UniformTypeIdentifiers

/// NSPasteboard 类型映射工具
public enum PasteboardTypeMapper {

    /// 剪贴板内容类型
    public enum ContentType: String, CaseIterable {
        case text
        case rtf
        case html
        case image
        case fileURL

        public var displayName: String {
            switch self {
            case .text: return "文本"
            case .rtf: return "富文本"
            case .html: return "HTML"
            case .image: return "图片"
            case .fileURL: return "文件"
            }
        }

        public var iconName: String {
            switch self {
            case .text: return "text.alignleft"
            case .rtf: return "doc.richtext"
            case .html: return "chevron.left.forwardslash.chevron.right"
            case .image: return "photo"
            case .fileURL: return "doc"
            }
        }
    }

    /// 从 NSPasteboardItem 推断内容类型
    static let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
    private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, jpeg]

    static func isWeChat(_ id: String?) -> Bool {
        id?.lowercased() == "com.tencent.xinwechat"
    }

    // 微信可能同时提供原图和临时文件引用。访达复制文件仍保留文件语义。
    static func preferredImage(in items: [NSPasteboardItem], source: String?) -> Data? {
        guard isWeChat(source) else { return nil }
        let files = items.filter { $0.types.contains(.fileURL) }
        // 视频、文档可能附带图片封面，不能把封面当作复制的内容。
        if let file = files.first {
            guard files.count == 1, let raw = file.string(forType: .fileURL),
                  let url = URL(string: raw), UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
            else { return nil }
        }
        for item in items {
            for type in imageTypes + [.fileContents] where item.types.contains(type) {
                guard let data = item.data(forType: type),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(source) > 0,
                      let uti = CGImageSourceGetType(source) as String?,
                      imageTypes.contains(where: { $0.rawValue == uti }) else { continue }
                return data
            }
        }
        return nil
    }

    static func imageType(for data: Data) -> NSPasteboard.PasteboardType {
        if data.starts(with: [0xff, 0xd8]) { return jpeg }
        return data.starts(with: [0x89, 0x50, 0x4e, 0x47]) ? .png : .tiff
    }

    static func fileItem(for url: URL) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setString(url.path, forType: .string)
        return item
    }

    public static func inferContentType(from item: NSPasteboardItem) -> ContentType? {
        let types = item.types
        if types.contains(.fileURL) { return .fileURL }
        if types.contains(where: imageTypes.contains) { return .image }
        if types.contains(.fileContents) { return .fileURL }
        if types.contains(.html) {
            return .html
        }
        if types.contains(.rtf) || types.contains(.rtfd) {
            return .rtf
        }
        if types.contains(.string) {
            return .text
        }
        return nil
    }

    /// 从剪贴板读取纯文本
    public static func readPlainText(from item: NSPasteboardItem) -> String? {
        if let text = item.string(forType: .string) {
            return text
        }
        if let rtfData = item.data(forType: .rtf),
           let attributed = NSAttributedString(rtf: rtfData, documentAttributes: nil) {
            return attributed.string
        }
        if let htmlData = item.data(forType: .html),
           let attributed = NSAttributedString(html: htmlData, documentAttributes: nil) {
            return attributed.string
        }
        return nil
    }

    /// 从剪贴板项读取原始数据
    /// - Parameters:
    ///   - item: 剪贴板项
    ///   - contentType: 内容类型
    ///   - pasteboard: 当前剪贴板（用于读取完整 URL 对象，解析文件引用 URL）
    public static func readRawData(from item: NSPasteboardItem, contentType: ContentType, pasteboard: NSPasteboard? = nil) -> Data? {
        switch contentType {
        case .text:
            if let text = item.string(forType: .string) {
                return text.data(using: .utf8)
            }
            return nil
        case .rtf:
            return item.data(forType: .rtf)
        case .html:
            return item.data(forType: .html)
        case .image:
            for type in imageTypes where item.types.contains(type) {
                if let data = item.data(forType: type), !data.isEmpty { return data }
            }
            return nil
        case .fileURL:
            // 优先从 pasteboard 读取 NSURL 对象，可正确解析 file:///.file/id=... 等文件引用 URL
            if let pb = pasteboard,
               let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
                for url in urls {
                    // 使用 standardizedFileURL 解析符号链接和文件引用，得到实际路径
                    let resolved = url.standardizedFileURL
                    if isSupportedFileURL(resolved) {
                        return resolved.path.data(using: .utf8)
                    }
                }
                return nil
            }
            // 回退：从 item 读取 fileURL 字符串
            if let urlString = item.string(forType: .fileURL) {
                // 如果是标准 file:// URL，解析出路径；否则直接存
                if urlString.hasPrefix("file://") {
                    // 尝试解析为 URL 再取路径，避免存储 file:///.file/id=... 这类引用 URL
                    if let url = URL(string: urlString) {
                        let resolved = url.standardizedFileURL
                        // 如果解析成功且是实际路径（非 /.file/id=...），使用解析后的路径
                        if !resolved.path.hasPrefix("/.file/"), isSupportedFileURL(resolved) {
                            return resolved.path.data(using: .utf8)
                        }
                    }
                }
                let fallbackURL = URL(fileURLWithPath: urlString)
                return isSupportedFileURL(fallbackURL) ? urlString.data(using: .utf8) : nil
            }
            return nil
        }
    }

    /// 只记录普通文件、普通文件夹和压缩包等常见文件；过滤 .app 等应用包。
    public static func isSupportedFileURL(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard path != Bundle.main.bundleURL.standardizedFileURL.path else { return false }

        let ext = standardized.pathExtension.lowercased()
        if ["app", "bundle", "framework", "plugin"].contains(ext) { return false }

        // 后台记录仅按路径判断，不读取其他 App 容器内的属性，避免触发系统授权窗。
        if let type = UTType(filenameExtension: ext),
           type.conforms(to: .applicationBundle) || type.conforms(to: .package) {
            return false
        }

        return true
    }
}
