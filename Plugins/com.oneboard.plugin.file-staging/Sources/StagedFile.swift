import Foundation

/// 暂存文件模型
struct StagedFile: Codable, Identifiable, Sendable {
    var id: Int64?
    var fileName: String
    var fileURL: String          // 文件绝对路径
    var fileSize: Int64
    var bookmarkData: Data?      // 安全域书签
    var thumbnailData: Data?     // 缩略图 PNG
    var stagedAt: Date

    /// Older versions wrote absolute file URLs. Use the same local path for
    /// duplicate detection, availability checks and cross-plugin transfers.
    var resolvedPath: String {
        guard fileURL.hasPrefix("file://"), let url = URL(string: fileURL) else { return fileURL }
        return url.standardizedFileURL.path
    }

    init(
        id: Int64? = nil,
        fileName: String,
        fileURL: String,
        fileSize: Int64,
        bookmarkData: Data? = nil,
        thumbnailData: Data? = nil,
        stagedAt: Date = Date()
    ) {
        self.id = id
        self.fileName = fileName
        self.fileURL = fileURL
        self.fileSize = fileSize
        self.bookmarkData = bookmarkData
        self.thumbnailData = thumbnailData
        self.stagedAt = stagedAt
    }

    /// 从 URL 创建
    init(url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() != "app" else { throw StagingError.notRegularFile }
        let resourceValues = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard resourceValues.isRegularFile == true else { throw StagingError.notRegularFile }
        self.fileName = url.lastPathComponent
        self.fileURL = url.path
        self.fileSize = Int64(resourceValues.fileSize ?? 0)
        self.stagedAt = Date()
        self.thumbnailData = nil
    }

    enum StagingError: LocalizedError {
        case notRegularFile
        var errorDescription: String? { "请选择普通文件" }
    }
}
