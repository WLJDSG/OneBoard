import AppKit
import GRDB
import XCTest
@testable import OneBoardKit
@testable import OneBoardPersistence

final class FileStagingThumbnailTests: XCTestCase {
    @MainActor
    private final class HeldThumbnails {
        var calls = 0
        var continuations: [Int: CheckedContinuation<Data?, Never>] = [:]
        func produce(_ url: URL, _ scale: CGFloat) async -> Data? {
            let index = calls
            calls += 1
            return await withCheckedContinuation { continuations[index] = $0 }
        }
        func finish(_ index: Int, data: Data? = nil) { continuations.removeValue(forKey: index)?.resume(returning: data) }
        func finishAll() {
            let pending = continuations.values
            continuations.removeAll()
            pending.forEach { $0.resume(returning: nil) }
        }
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    @MainActor
    func testStagingPublishesBeforePreviewDeduplicatesAndIgnoresLateRemovedPreview() async throws {
        let database = try DatabaseQueue()
        try await database.write { try V2_CreateFileStageTable.migrate($0) }
        let repository = FileStagingRepository(dbManager: DatabaseManager(queue: database))
        let held = HeldThumbnails()
        let thumbnails = FileThumbnailQueue(producer: held.produce)
        let model = FileStagingViewModel(repository: repository, thumbnailQueue: thumbnails)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("staging".utf8).write(to: url)
        defer { held.finishAll(); try? FileManager.default.removeItem(at: url) }
        model.addFile(url: url)
        model.addFile(url: url)
        await waitUntil { model.stagedFiles.count == 1 && held.calls == 1 }
        XCTAssertNil(model.stagedFiles.first?.thumbnailData)
        let oldFile = try XCTUnwrap(model.stagedFiles.first)
        await model.removeFile(oldFile)
        XCTAssertTrue(model.stagedFiles.isEmpty)
        model.addFile(url: url)
        await waitUntil { model.stagedFiles.count == 1 && held.calls == 2 }
        XCTAssertNotEqual(model.stagedFiles.first?.id, oldFile.id)
        held.finish(0, data: Data([9])) // 模拟系统取消后仍然到达的旧回调。
        held.finish(1) // 缩略图失败仍保留暂存文件。
        await waitUntil { thumbnails.isIdle }
        await model.reloadFiles()
        XCTAssertEqual(model.stagedFiles.count, 1)
        XCTAssertNil(model.stagedFiles.first?.thumbnailData)
        XCTAssertNil(model.stagingError)
        let stored = try await repository.fetchAll()
        XCTAssertEqual(stored.count, 1)
    }

    @MainActor
    func testLaterSuccessfulFileDoesNotHideEarlierDropError() async throws {
        let database = try DatabaseQueue()
        try await database.write { try V2_CreateFileStageTable.migrate($0) }
        let model = FileStagingViewModel(repository: FileStagingRepository(dbManager: DatabaseManager(queue: database)),
            thumbnailQueue: FileThumbnailQueue(producer: { _, _ in nil }))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("staging".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        model.addFile(url: url.deletingLastPathComponent())
        await waitUntil { model.stagingError != nil }
        let error = model.stagingError
        model.addFile(url: url)
        await waitUntil { model.stagedFiles.count == 1 }
        XCTAssertEqual(model.stagingError, error)
        await model.removeFile(try XCTUnwrap(model.stagedFiles.first))
        model.stagingError = nil // 用户显式关闭上一条提示。
        model.addFile(url: url)
        model.addFile(url: url.appendingPathExtension("app"))
        let rejection = try XCTUnwrap(model.stagingError)
        await waitUntil { model.stagedFiles.count == 1 }
        XCTAssertEqual(model.stagingError, rejection)
    }

    @MainActor
    func testQueueLimitsConcurrencyDeduplicatesAndCancelsPendingAndActiveWork() async {
        let held = HeldThumbnails()
        let queue = FileThumbnailQueue(producer: held.produce)
        defer { held.finishAll() }
        var completed: [Int64] = []
        for id: Int64 in [1, 1, 2, 3, 4] {
            queue.enqueue(id: id, url: URL(fileURLWithPath: "/tmp/\(id)"), scale: 1) { _ in completed.append(id) }
        }
        await waitUntil { held.calls == 2 }
        XCTAssertEqual(held.continuations.count, 2)
        queue.cancel(id: 4)
        held.finish(0, data: Data([1]))
        await waitUntil { held.calls == 3 }
        XCTAssertEqual(held.continuations.count, 2)
        queue.cancelAll()
        XCTAssertFalse(queue.isIdle)
        held.finish(1, data: Data([2]))
        held.finish(2, data: Data([3]))
        await waitUntil { queue.isIdle }
        XCTAssertEqual(completed, [1])
        queue.enqueue(id: 5, url: URL(fileURLWithPath: "/tmp/5"), scale: 1) { _ in completed.append(5) }
        await waitUntil { held.calls == 4 }
        held.finish(3, data: Data([5]))
        await waitUntil { queue.isIdle }
        XCTAssertEqual(completed, [1, 5])
        queue.enqueue(id: 6, url: URL(fileURLWithPath: "/tmp/6"), scale: 1) { _ in completed.append(6) }
        queue.cancelAll() // Task 尚未开始也必须归还槽位，且不能调用 producer。
        await waitUntil { queue.isIdle }
        XCTAssertEqual(held.calls, 4)
    }

    @MainActor
    func testCancelledProducerRetainsSlotUntilItActuallyReturns() async {
        let held = HeldThumbnails()
        let queue = FileThumbnailQueue(producer: held.produce)
        defer { held.finishAll() }
        for id: Int64 in 1...3 {
            queue.enqueue(id: id, url: URL(fileURLWithPath: "/tmp/\(id)"), scale: 1) { _ in }
        }
        await waitUntil { held.calls == 2 }
        queue.cancel(id: 1)
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(held.calls, 2, "取消尚未返回的 producer 不能提前释放并发槽位")
        held.finish(0)
        await waitUntil { held.calls == 3 }
        held.finishAll()
        await waitUntil { queue.isIdle }
        for id: Int64 in 4...6 {
            queue.enqueue(id: id, url: URL(fileURLWithPath: "/tmp/\(id)"), scale: 1) { _ in }
        }
        await waitUntil { held.calls == 5 }
        queue.cancelAll()
        queue.enqueue(id: 7, url: URL(fileURLWithPath: "/tmp/7"), scale: 1) { _ in }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(held.calls, 5, "cancelAll 后的新任务也必须等待旧 producer 返回")
        held.finish(3)
        await waitUntil { held.calls == 6 }
        held.finishAll()
        await waitUntil { queue.isIdle }
    }

    func testMetadataCanBeStagedBeforeThumbnailAndRejectsDirectories() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("staging".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try StagedFile(url: url)
        XCTAssertEqual(file.fileSize, 7)
        XCTAssertEqual(file.fileURL, url.path)
        XCTAssertNil(file.thumbnailData)
        XCTAssertThrowsError(try StagedFile(url: url.deletingLastPathComponent()))
        XCTAssertThrowsError(try StagedFile(url: URL(string: "https://example.com/file.txt")!))
    }

    func testLateThumbnailCannotResurrectRemovedFileOrChangeReaddedFile() async throws {
        let queue = try DatabaseQueue()
        try await queue.write { try V2_CreateFileStageTable.migrate($0) }
        let repository = FileStagingRepository(dbManager: DatabaseManager(queue: queue))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("preview".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try StagedFile(url: url)
        let oldID = try await repository.insert(file)
        let firstPreview = Data([1, 2, 3])
        try await repository.updateThumbnail(firstPreview, id: oldID)
        let first = try await repository.fetchAll()
        XCTAssertEqual(first.first?.thumbnailData, firstPreview)
        try await repository.delete(id: oldID)
        try await repository.updateThumbnail(Data([9]), id: oldID)
        let afterRemoval = try await repository.fetchAll()
        XCTAssertTrue(afterRemoval.isEmpty)
        let newID = try await repository.insert(file)
        XCTAssertNotEqual(newID, oldID)
        try await repository.updateThumbnail(Data([9]), id: oldID)
        let afterReadd = try await repository.fetchAll()
        XCTAssertEqual(afterReadd.count, 1)
        XCTAssertEqual(afterReadd.first?.id, newID)
        XCTAssertNil(afterReadd.first?.thumbnailData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        _ = try await repository.deleteAll()
        try await repository.updateThumbnail(Data([9]), id: newID)
        let afterClear = try await repository.fetchAll()
        XCTAssertTrue(afterClear.isEmpty)
    }

    @MainActor
    func testQuickLookProducesDecodablePNGWithoutBlockingMainQueue() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.bitmapData?.initialize(repeating: 128, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let finished = expectation(description: "Quick Look completion")
        let mainQueue = expectation(description: "main queue remains available")
        Task {
            let data = await FileIconProvider.thumbnailData(for: url, scale: 1)
            XCTAssertNotNil(data.flatMap(NSImage.init(data:)))
            finished.fulfill()
        }
        DispatchQueue.main.async { mainQueue.fulfill() }
        await fulfillment(of: [mainQueue], timeout: 1)
        await fulfillment(of: [finished], timeout: 15)
        let cancelled = Task { await FileIconProvider.thumbnailData(for: url) }
        cancelled.cancel()
        let cancelledData = await cancelled.value
        XCTAssertNil(cancelledData)
    }

    @MainActor
    func testSavedPreviewDecodesAndInvalidPreviewFallsBackToCachedIcon() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("preview".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var file = try StagedFile(url: url)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 256,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.bitmapData?.initialize(repeating: 128, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        file.thumbnailData = bitmap.representation(using: .png, properties: [:])
        let preview = await FileStagingImageCache.image(for: file)
        XCTAssertEqual(preview.size, NSSize(width: 192, height: 96))
        let cached = await FileStagingImageCache.image(for: file)
        XCTAssertTrue(preview === cached)
        file.thumbnailData = Data([1, 2, 3])
        let fallback = await FileStagingImageCache.image(for: file)
        XCTAssertGreaterThan(fallback.size.width, 0)
        let cachedFallback = await FileStagingImageCache.image(for: file)
        XCTAssertTrue(fallback === cachedFallback)
    }
}
