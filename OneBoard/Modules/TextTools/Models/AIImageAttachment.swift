import OneBoardCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct AIImageAttachment: Identifiable, Equatable, Sendable {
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

    static let maxCount = 4
    static let maxSourceBytes = 20 * 1024 * 1024

    static func load(url: URL) throws -> Self {
        guard url.isFileURL else { throw TextToolError(message: "请拖入本机图片文件") }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxSourceBytes + 1) ?? Data()
        return try prepare(data: data, name: url.lastPathComponent)
    }

    /// 限制解码尺寸、移除元数据，以标准 PNG/JPEG 发送给不同供应商。
    static func prepare(data: Data, name: String) throws -> Self {
        guard data.count <= maxSourceBytes else { throw TextToolError(message: "单张图片不能超过 20 MB") }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue * height.doubleValue <= 100_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3072
              ] as CFDictionary) else { throw TextToolError(message: "无法读取图片，请使用 PNG、JPEG、HEIC 或其他系统支持的图片") }
        for (type, mime) in [(UTType.png, "image/png"), (UTType.jpeg, "image/jpeg")] {
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            if CGImageDestinationFinalize(destination), output.length <= 4 * 1024 * 1024 {
                return Self(id: UUID(), name: name, data: output as Data, mimeType: mime)
            }
        }
        throw TextToolError(message: "图片过大，请裁剪报错区域后重试")
    }
}
