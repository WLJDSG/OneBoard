import Foundation
import GRDB

/// 暂存文件模型
struct StagedFile: Codable, Identifiable, Sendable {
    var id: Int64?
    var fileName: String
    var fileURL: String          // 文件绝对路径
    var fileSize: Int64
    var bookmarkData: Data?      // 安全域书签
    var thumbnailData: Data?     // 缩略图 PNG
    var stagedAt: Date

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

// MARK: - 批处理产物

/// 快压、抽音频、打包等操作的结果。独立于“拖入暂存”的文件列表，
/// 存在期间可直接拖到 Finder 或另存，方便在独立窗口里连续处理。
struct StagedProcessingOutput: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let title: String
    let byteCount: Int64
    let createdAt: Date

    init(id: UUID = UUID(), url: URL, title: String, byteCount: Int64, createdAt: Date = Date()) {
        self.id = id
        self.url = url
        self.title = title
        self.byteCount = byteCount
        self.createdAt = createdAt
    }
}

// MARK: - GRDB Record

extension StagedFile: FetchableRecord, PersistableRecord {
    static let databaseTableName = "staged_files"

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let fileName = Column(CodingKeys.fileName)
        static let fileURL = Column(CodingKeys.fileURL)
        static let fileSize = Column(CodingKeys.fileSize)
        static let bookmarkData = Column(CodingKeys.bookmarkData)
        static let thumbnailData = Column(CodingKeys.thumbnailData)
        static let stagedAt = Column(CodingKeys.stagedAt)
    }
}
