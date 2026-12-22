import AppKit
import Foundation
import ImageIO

enum HistoryMediaType: String, Codable, Equatable {
    case screenshot
    case recording
}

struct ScreenshotHistoryRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    var pixelWidth: Int
    var pixelHeight: Int
    var displayWidth: CGFloat
    var displayHeight: CGFloat
    var isLongScreenshot: Bool
    var sourceAction: String
    var layers: [PersistedAnnotationLayer]
    var mediaType: HistoryMediaType
    var durationSeconds: Double?
    var videoPath: String?

    var hasAnnotations: Bool { !layers.isEmpty }
    var isRecording: Bool { mediaType == .recording }
    var displaySize: CGSize { CGSize(width: displayWidth, height: displayHeight) }
    var pixelSizeDescription: String { "\(pixelWidth) × \(pixelHeight)" }

    var formattedDuration: String {
        let total = max(0, Int((durationSeconds ?? 0).rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    init(
        id: UUID,
        createdAt: Date,
        updatedAt: Date,
        pixelWidth: Int,
        pixelHeight: Int,
        displayWidth: CGFloat,
        displayHeight: CGFloat,
        isLongScreenshot: Bool,
        sourceAction: String,
        layers: [PersistedAnnotationLayer],
        mediaType: HistoryMediaType = .screenshot,
        durationSeconds: Double? = nil,
        videoPath: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.isLongScreenshot = isLongScreenshot
        self.sourceAction = sourceAction
        self.layers = layers
        self.mediaType = mediaType
        self.durationSeconds = durationSeconds
        self.videoPath = videoPath
    }

    enum CodingKeys: String, CodingKey {
        case id, createdAt, updatedAt, pixelWidth, pixelHeight, displayWidth, displayHeight
        case isLongScreenshot, sourceAction, layers, mediaType, durationSeconds, videoPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        pixelWidth = try c.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decode(Int.self, forKey: .pixelHeight)
        displayWidth = try c.decode(CGFloat.self, forKey: .displayWidth)
        displayHeight = try c.decode(CGFloat.self, forKey: .displayHeight)
        isLongScreenshot = try c.decode(Bool.self, forKey: .isLongScreenshot)
        sourceAction = try c.decode(String.self, forKey: .sourceAction)
        layers = try c.decode([PersistedAnnotationLayer].self, forKey: .layers)
        mediaType = try c.decodeIfPresent(HistoryMediaType.self, forKey: .mediaType) ?? .screenshot
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        videoPath = try c.decodeIfPresent(String.self, forKey: .videoPath)
    }
}

/// 跨进程截图历史存储：保存原图、成品图与可编辑标注图层 JSON，按用户设置保留历史。
@MainActor
final class ScreenshotHistoryStore: ObservableObject {
    static let shared = ScreenshotHistoryStore()
    static let didChangeNotificationName = Notification.Name("com.oneboard.screenshotHistoryDidChange")
    static let maxRecords = 50

    @Published private(set) var records: [ScreenshotHistoryRecord] = []

    private let rootDirectory: URL
    private let fileManager: FileManager
    private let userDefaults: UserDefaults
    private let customMaxCount: Int?
    private final class Thumbnail {
        let image: NSImage
        let created = ContinuousClock.now
        init(_ image: NSImage) { self.image = image }
    }
    private let thumbnailCache = NSCache<NSUUID, Thumbnail>()
    @Published private(set) var initialLoadPending = true
    private var reading = false
    private var readAgain = false
    private var retentionDate: Date?
    private var notifyAfterRetention = false
    private let fullImageCache = NSCache<NSUUID, NSImage>()
    private var distributedObserver: NSObjectProtocol?

    init(
        rootDirectory: URL? = nil,
        fileManager: FileManager = .default,
        maxCount: Int? = nil,
        userDefaults: UserDefaults = .standard,
        observeDistributedChanges: Bool = true
    ) {
        self.fileManager = fileManager
        self.userDefaults = userDefaults
        self.customMaxCount = maxCount.map { max(1, $0) }
        thumbnailCache.countLimit = 40
        thumbnailCache.totalCostLimit = 32 * 1024 * 1024
        fullImageCache.countLimit = 4
        fullImageCache.totalCostLimit = 24 * 1024 * 1024
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            self.rootDirectory = AppStoragePaths.screenshotHistoryDir
        }
        retentionDate = Date()
        reload()

        if observeDistributedChanges {
            distributedObserver = DistributedNotificationCenter.default().addObserver(
                forName: Self.didChangeNotificationName,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reload()
                }
            }
        }
    }

    deinit {
        if let distributedObserver {
            DistributedNotificationCenter.default().removeObserver(distributedObserver)
        }
    }

    /// 初始化和首次弹窗经常在同一轮发生。最多保留一个进行中的读取和一次补读。
    func reload() {
        readAgain = true
        guard !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            while readAgain {
                readAgain = false
                let snapshot = await Self.readMetadata(rootDirectory, fileManager: fileManager)
                // 读取中若有写入或跨进程通知，不能用过期数据覆盖新记录或执行保留策略。
                guard !readAgain else { continue }
                if let snapshot {
                    if records != snapshot {
                        let previous = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                        for record in snapshot where previous[record.id] != record {
                            thumbnailCache.removeObject(forKey: record.id as NSUUID)
                            fullImageCache.removeObject(forKey: record.id as NSUUID)
                        }
                        records = snapshot
                    }
                    if let date = retentionDate {
                        retentionDate = nil
                        pruneExcessRecordsIfNeeded(now: date)
                    }
                    if notifyAfterRetention {
                        notifyAfterRetention = false
                        postChange()
                    }
                }
                if initialLoadPending { initialLoadPending = false }
            }
        }
    }

    private nonisolated static func readMetadata(_ root: URL, fileManager: FileManager) async -> [ScreenshotHistoryRecord]? {
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        } catch {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded: [ScreenshotHistoryRecord] = entries.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")),
                  let record = try? decoder.decode(ScreenshotHistoryRecord.self, from: data),
                  UUID(uuidString: folder.lastPathComponent) == record.id else { return nil }
            return record
        }
        return loaded.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func postChange() {
        DistributedNotificationCenter.default().postNotificationName(Self.didChangeNotificationName, object: nil, userInfo: nil, deliverImmediately: true)
    }

    private func didWrite(_ record: ScreenshotHistoryRecord) {
        thumbnailCache.removeObject(forKey: record.id as NSUUID)
        fullImageCache.removeObject(forKey: record.id as NSUUID)
        // 同一进程立刻能打开刚保存的图片。完整目录读取结束后才执行清理。
        records = ([record] + records.filter { $0.id != record.id }).sorted { $0.updatedAt > $1.updatedAt }
        retentionDate = Date()
        reload()
        postChange()
    }

    @discardableResult
    func save(
        existingID: UUID? = nil,
        baseImage: NSImage,
        renderedImage: NSImage,
        displaySize: CGSize,
        layers: [AnnotationLayer],
        isLongScreenshot: Bool,
        sourceAction: String,
        now: Date = Date()
    ) -> ScreenshotHistoryRecord? {
        guard let basePNG = baseImage.pngData,
              let renderedPNG = renderedImage.pngData else {
            return nil
        }

        let id = existingID ?? UUID()
        let folder = recordFolder(for: id)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let existing = records.first(where: { $0.id == id })
        let pixelSize = AnnotationService.pixelSize(for: baseImage)
        let record = ScreenshotHistoryRecord(
            id: id,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now,
            pixelWidth: max(1, Int(pixelSize.width)),
            pixelHeight: max(1, Int(pixelSize.height)),
            displayWidth: max(1, displaySize.width),
            displayHeight: max(1, displaySize.height),
            isLongScreenshot: existing?.isLongScreenshot ?? isLongScreenshot,
            sourceAction: sourceAction,
            layers: layers.map { $0.persisted() }
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        do {
            try basePNG.write(to: folder.appendingPathComponent("base.png"), options: .atomic)
            try renderedPNG.write(to: folder.appendingPathComponent("rendered.png"), options: .atomic)
            let metaData = try encoder.encode(record)
            try metaData.write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        } catch {
            AppLogger.screenshot.error("[ScreenshotHistoryStore] 保存失败: \(error)")
            return nil
        }

        didWrite(record)
        return record
    }

    func delete(id: UUID) {
        let cacheKey = id as NSUUID
        thumbnailCache.removeObject(forKey: cacheKey)
        fullImageCache.removeObject(forKey: cacheKey)
        try? fileManager.removeItem(at: recordFolder(for: id))
        reload()
        DistributedNotificationCenter.default().postNotificationName(Self.didChangeNotificationName, object: nil, userInfo: nil, deliverImmediately: true)
    }

    func clearAll() {
        for record in records {
            try? fileManager.removeItem(at: recordFolder(for: record.id))
        }
        clearThumbnailCache()
        reload()
        DistributedNotificationCenter.default().postNotificationName(Self.didChangeNotificationName, object: nil, userInfo: nil, deliverImmediately: true)
    }

    @discardableResult
    func appendRecording(
        videoURL: URL,
        thumbnailImage: NSImage,
        durationSeconds: Double,
        pixelWidth: Int,
        pixelHeight: Int,
        now: Date = Date()
    ) async -> ScreenshotHistoryRecord? {
        guard let png = thumbnailImage.pngData else { return nil }
        let id = UUID()
        let folder = recordFolder(for: id)
        let localCopyURL = folder.appendingPathComponent("recording.mp4")

        let record = ScreenshotHistoryRecord(
            id: id,
            createdAt: now,
            updatedAt: now,
            pixelWidth: max(1, pixelWidth),
            pixelHeight: max(1, pixelHeight),
            displayWidth: max(1, CGFloat(pixelWidth)),
            displayHeight: max(1, CGFloat(pixelHeight)),
            isLongScreenshot: false,
            sourceAction: "录屏",
            layers: [],
            mediaType: .recording,
            durationSeconds: max(0, durationSeconds),
            videoPath: localCopyURL.path
        )

        do {
            try await Self.storeRecording(record, source: videoURL, thumbnail: png, folder: folder, manager: fileManager)
        } catch {
            AppLogger.screenshot.error("[ScreenshotHistoryStore] 保存录屏记录失败，错误码 \((error as NSError).code)")
            return nil
        }

        didWrite(record)
        return record
    }

    // Metadata readers in the other process must never see a partially copied video.
    private nonisolated static func storeRecording(_ record: ScreenshotHistoryRecord, source: URL,
        thumbnail: Data, folder: URL, manager: FileManager) async throws {
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize, size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let root = folder.deletingLastPathComponent()
        let staging = root.appendingPathComponent(".pending-\(record.id.uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try Task.checkCancellation()
            let copy = staging.appendingPathComponent("recording.mp4")
            try manager.copyItem(at: source, to: copy)
            let saved = try copy.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard saved.isRegularFile == true, saved.isSymbolicLink == false, saved.fileSize == size else {
                throw CocoaError(.fileWriteUnknown)
            }
            try thumbnail.write(to: staging.appendingPathComponent("base.png"))
            try thumbnail.write(to: staging.appendingPathComponent("rendered.png"))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(record).write(to: staging.appendingPathComponent("meta.json"))
            try Task.checkCancellation()
            try manager.moveItem(at: staging, to: folder)
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
    }

    func videoURL(for record: ScreenshotHistoryRecord) -> URL? {
        if let path = record.videoPath, !path.isEmpty, fileManager.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        let localCopy = recordFolder(for: record.id).appendingPathComponent("recording.mp4")
        if fileManager.fileExists(atPath: localCopy.path) {
            return localCopy
        }
        return nil
    }

    @discardableResult
    func exportRecordingToDesktop(for record: ScreenshotHistoryRecord) -> URL? {
        guard let sourceURL = videoURL(for: record) else { return nil }
        let desktop = fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let destURL = desktop.appendingPathComponent("OneBoard 录屏 \(formatter.string(from: Date())).mp4")
        do {
            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            try fileManager.copyItem(at: sourceURL, to: destURL)
            return destURL
        } catch {
            return nil
        }
    }

    func baseImage(for record: ScreenshotHistoryRecord) -> NSImage? {
        NSImage(contentsOf: recordFolder(for: record.id).appendingPathComponent("base.png"))
    }

    /// 完整分辨率渲染图：仅在编辑、复制、导出时按需读取，最多缓存 4 张（<=24MB）。
    func renderedImage(for record: ScreenshotHistoryRecord) -> NSImage? {
        let key = record.id as NSUUID
        if let cached = fullImageCache.object(forKey: key) {
            return cached
        }
        let renderedURL = recordFolder(for: record.id).appendingPathComponent("rendered.png")
        let img = NSImage(contentsOf: renderedURL) ?? baseImage(for: record)
        if let img {
            let cost = max(1, Int(record.pixelWidth * record.pixelHeight * 4))
            fullImageCache.setObject(img, forKey: key, cost: cost)
        }
        return img
    }

    /// 时间轴卡片持有加载任务，离屏或关窗时自动取消。两个串行解码通道限制大 PNG 同时展开的数量。
    private actor DecoderLane {
        func load(folder: URL, maxPixelSize: Int) -> CGImage? {
            guard !Task.isCancelled else { return nil }
            return autoreleasepool {
                for name in ["rendered.png", "base.png"] {
                    guard !Task.isCancelled else { return nil }
                    if let image = ScreenshotHistoryStore.makeThumbnailCGImage(
                        at: folder.appendingPathComponent(name), maxPixelSize: maxPixelSize
                    ) { return image }
                }
                return nil
            }
        }
    }

    private let decoders = [DecoderLane(), DecoderLane()]

    func cachedThumbnail(for record: ScreenshotHistoryRecord) -> NSImage? {
        let key = record.id as NSUUID
        guard let entry = thumbnailCache.object(forKey: key) else { return nil }
        guard entry.created.duration(to: .now) < .seconds(180) else {
            thumbnailCache.removeObject(forKey: key)
            return nil
        }
        return entry.image
    }

    func thumbnailImage(for record: ScreenshotHistoryRecord) async -> NSImage? {
        if let cached = cachedThumbnail(for: record) { return cached }
        guard !Task.isCancelled, let index = records.firstIndex(of: record) else { return nil }
        let lane = decoders[index % decoders.count]
        guard let pixels = await lane.load(folder: recordFolder(for: record.id), maxPixelSize: 560),
              !Task.isCancelled, records.contains(record) else { return nil }
        let image = NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
        thumbnailCache.setObject(Thumbnail(image), forKey: record.id as NSUUID, cost: pixels.bytesPerRow * pixels.height)
        return image
    }

    func clearThumbnailCache() {
        thumbnailCache.removeAllObjects()
        fullImageCache.removeAllObjects()
    }

    nonisolated private static func makeThumbnailCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func renderedPNGData(for record: ScreenshotHistoryRecord) -> Data? {
        let renderedURL = recordFolder(for: record.id).appendingPathComponent("rendered.png")
        if let data = try? Data(contentsOf: renderedURL), !data.isEmpty {
            return data
        }
        let baseURL = recordFolder(for: record.id).appendingPathComponent("base.png")
        if let data = try? Data(contentsOf: baseURL), !data.isEmpty {
            return data
        }
        return renderedImage(for: record)?.pngData
    }

    private func recordFolder(for id: UUID) -> URL {
        rootDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private var effectiveMaxCount: Int {
        if let customMaxCount { return customMaxCount }
        let stored = userDefaults.integer(forKey: Constants.UserDefaultsKeys.screenshotHistoryMaxCount)
        return stored > 0 ? stored : Constants.defaultScreenshotHistoryMaxCount
    }

    private var effectiveRetentionDays: Int {
        if userDefaults.object(forKey: Constants.UserDefaultsKeys.screenshotHistoryRetentionDays) == nil {
            return Constants.defaultScreenshotHistoryRetentionDays
        }
        return userDefaults.integer(forKey: Constants.UserDefaultsKeys.screenshotHistoryRetentionDays)
    }

    func applyRetentionPolicy(now: Date = Date()) {
        retentionDate = now
        notifyAfterRetention = true
        reload()
    }

    private func pruneExcessRecordsIfNeeded(now: Date) {
        let days = effectiveRetentionDays
        let cutoff = days > 0 ? Calendar.current.date(byAdding: .day, value: -days, to: now) : nil
        let limit = effectiveMaxCount
        var removed = Set<UUID>()
        for (index, item) in records.enumerated() {
            guard index >= limit || cutoff.map({ item.updatedAt < $0 }) == true else { continue }
            do {
                try fileManager.removeItem(at: recordFolder(for: item.id))
                removed.insert(item.id)
                thumbnailCache.removeObject(forKey: item.id as NSUUID)
                fullImageCache.removeObject(forKey: item.id as NSUUID)
            } catch {
                AppLogger.screenshot.warning("[ScreenshotHistoryStore] 过期记录清理失败")
            }
        }
        if !removed.isEmpty {
            records.removeAll { removed.contains($0.id) }
            notifyAfterRetention = true
        }
    }
}
