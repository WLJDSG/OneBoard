import AppKit
import QuickLookThumbnailing

@MainActor
private final class ThumbnailGeneratorStub {
    var pending: [(QLThumbnailGenerator.Request, (NSImage?) -> Void)] = []
    var cancelledCallbacks: [(NSImage?) -> Void] = []
    var started = 0
    var peak = 0
    func generate(_ request: QLThumbnailGenerator.Request, completion: @escaping (NSImage?) -> Void) {
        pending.append((request, completion))
        started += 1
        peak = max(peak, pending.count)
    }
    func cancel(_ request: QLThumbnailGenerator.Request) {
        if let index = pending.firstIndex(where: { $0.0 === request }) {
            cancelledCallbacks.append(pending.remove(at: index).1)
        }
    }
    func finish(_ image: NSImage?) { pending.removeFirst().1(image) }
}

@MainActor
private final class ScrollRows: NSObject, NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int { 100 }
}

@main
struct FolderThumbnailChecks {
    @MainActor static func main() async throws {
        func entry(_ index: Int, local: Bool = true, directory: Bool = false) -> FolderEntry {
            FolderEntry(url: URL(fileURLWithPath: "/tmp/oneboard-thumbnail-check/\(index).txt"), name: "\(index).txt",
                isDirectory: directory, isPackage: false, isLink: false, isLocal: local, size: 0, modified: nil)
        }
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 112, height: 118)
        layout.minimumInteritemSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        for (width, columns): (CGFloat, Int) in [(0, 1), (135, 1), (136, 1), (255, 1), (256, 2), (360, 2), (375, 2), (376, 3), (480, 3), (496, 4)] {
            assert(FolderGridNavigation.columnCount(width: width, layout: layout) == columns)
        }
        let rows = ScrollRows()
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 360, height: 3200))
        table.style = .plain
        table.rowHeight = 32
        table.addTableColumn(NSTableColumn(identifier: .init("name")))
        table.dataSource = rows
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 180))
        scroll.documentView = table
        table.reloadData()
        scroll.tile()
        FolderScrollPosition.restore(0, in: scroll)
        let topInset = scroll.contentView.contentInsets.top
        assert(topInset > 0) // Use AppKit's real table header geometry.
        assert(abs(scroll.contentView.bounds.minY + topInset) < 0.01)
        assert(table.rect(ofRow: 0).minY >= scroll.contentView.bounds.minY + topInset)
        FolderScrollPosition.restore(320, in: scroll)
        assert(abs(FolderScrollPosition.capture(in: scroll) - 320) < 0.01)
        assert(abs(scroll.contentView.bounds.minY - (320 - topInset)) < 0.01)
        scroll.contentView.automaticallyAdjustsContentInsets = false
        scroll.contentView.contentInsets = NSEdgeInsetsZero
        FolderScrollPosition.restore(320, in: scroll)
        assert(abs(scroll.contentView.bounds.minY - 320) < 0.01)
        assert(abs(FolderScrollPosition.capture(in: scroll) - 320) < 0.01)
        FolderScrollPosition.restore(0, in: scroll)
        assert(abs(scroll.contentView.bounds.minY) < 0.01)
        print("PASS: table header visibility, logical scroll restoration and mode inset changes")
        func drain() async { for _ in 0..<10 { await Task.yield() } }
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 32, bitsPerPixel: 32)!
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.addRepresentation(pixels)

        let generator = ThumbnailGeneratorStub()
        let provider = FolderThumbnailProvider(cacheLimit: 512, generate: generator.generate, cancel: generator.cancel)
        var completed = 0
        var failures = 0
        let ids = (0..<8).map { index in
            provider.request(entry(index)) { result in
                completed += 1
                if result == nil { failures += 1 }
            }!
        }
        assert(generator.pending.count == 4 && generator.started == 4)
        provider.cancel(ids[7]) // Queued work must never start.
        provider.cancel(ids[0]) // Active cancellation starts one waiting item.
        assert(generator.started == 5 && generator.pending.count == 4)
        generator.cancelledCallbacks.first?(image)
        await drain()
        assert(completed == 0) // A late cancelled result must not reach a reused item.
        generator.finish(nil)
        await drain()
        while !generator.pending.isEmpty {
            generator.finish(image)
            await drain()
            assert(provider.cachedBytes <= 512)
        }
        assert(completed == 6 && failures == 1 && generator.peak == 4 && generator.started == 7)
        assert(provider.request(entry(100, local: false)) { _ in assertionFailure("download requested") } == nil)
        assert(provider.request(entry(101, directory: true)) { _ in assertionFailure("directory preview requested") } == nil)
        provider.cancelAll()
        assert(provider.cachedBytes == 0)

        let cacheGenerator = ThumbnailGeneratorStub()
        let cache = FolderThumbnailProvider(cacheLimit: 512, generate: cacheGenerator.generate, cancel: cacheGenerator.cancel)
        for index in 0..<2 {
            _ = cache.request(entry(index)) { _ in }
            cacheGenerator.finish(image)
            await drain()
        }
        assert(cache.cachedBytes == 512)
        var hit = false
        assert(cache.request(entry(0)) { hit = $0 === image } == nil && hit)
        _ = cache.request(entry(2)) { _ in }
        cacheGenerator.finish(image)
        await drain()
        assert(cache.cachedBytes == 512)
        assert(cache.request(entry(0)) { _ in } == nil) // Recently used item survives.
        assert(cache.request(entry(1)) { _ in } != nil) // Oldest item was evicted.
        var lateDelivered = false
        _ = cache.request(entry(3)) { _ in lateDelivered = true }
        cache.cancelAll()
        for callback in cacheGenerator.cancelledCallbacks { callback(image) }
        await drain()
        assert(!lateDelivered && cache.cachedBytes == 0 && cacheGenerator.pending.isEmpty)
        print("PASS: thumbnail concurrency, active/queued cancellation, stale callbacks, failure fallback, offline guard and bounded LRU cache")
    }
}
