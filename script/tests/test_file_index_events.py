"""临时目录实测 FSEvents，合成事件验证合并、范围切换和定向补扫，不接触应用数据库。"""
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
services = root / "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services"
index = (services / "ScreenMemoryFileIndexer.swift").read_text()
watcher = (services / "ScreenMemoryFileIndexer+HotspotWatcher.swift").read_text()


def section(start, end):
    pos = index.index(start)
    return index[pos:index.index(end, pos)]


# 保留实际监听、队列、过滤和事件合并逻辑。测试存储只接收夹具文件名，用信号量模拟慢卷。
program = """
import Foundation
import CoreServices
struct AppLogger {
    static let shared = AppLogger()
    func info(_ text: String) {}
    func error(_ text: String) { fatalError(text) }
}
enum WebArchiveService { static let archiveDirectoryURL: URL? = nil }
enum ScreenMemoryImageIndex { static let extensions: Set<String> = [] }
final class FixtureStore: @unchecked Sendable {
    struct FileIndexSnapshot { let modifiedAt: TimeInterval? }
    let wrote = DispatchSemaphore(value: 0)
    var files = [String]()
    var metadata = [String: (time: Double, count: Int)]()
    func indexedMetadata(paths: [String]) throws -> [String: (time: Double, count: Int)] {
        precondition(paths.count <= 16)
        return metadata.filter { paths.contains($0.key) }
    }
    func deleteFileIndex(path: String) throws { metadata.removeValue(forKey: path) }
    func saveFileChunks(path: String, fileName: String, modifiedAt: TimeInterval, chunks: [String],
                        snapshot: FileIndexSnapshot?) throws -> Bool {
        precondition(chunks == ["sample"] && snapshot != nil)
        precondition(snapshot?.modifiedAt == metadata[path]?.time)
        metadata[path] = (modifiedAt, chunks.count)
        files.append(fileName)
        wrote.signal()
        return true
    }
}
"""
program += section("enum ScreenMemoryFileIndexScopeMode", "/// 文件索引器")
program += """
final class ScreenMemoryFileIndexer: @unchecked Sendable {
    static let isEnabled = true
    static let scopeMode = ScreenMemoryFileIndexScopeMode.custom
    static var customDirectories = [URL]()
    let store = FixtureStore()
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let repaired = DispatchSemaphore(value: 0)
    var repairs = [[String]]()
    func scanIncremental(dirs: [URL]? = nil, limit: Int, fullList: Bool) throws -> Int {
        if let dirs {
            precondition(!fullList && !dirs.isEmpty && dirs.count <= 32 && limit == 128)
            repairs.append(dirs.map { $0.path })
            repaired.signal()
            return 0
        }
        started.signal()
        precondition(release.wait(timeout: .now() + 25) == .success)
        return 0
    }
    func indexImage(_ url: URL, modifiedAt: TimeInterval, snapshot: FixtureStore.FileIndexSnapshot?) throws -> Bool { false }
    static func extractText(from url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    static func chunkText(_ text: String, maxChunks: Int) -> [String] { [text] }
"""
program += section("    static let enabledDefaultsKey", "    /// 是否启用")
program += section("    static var configuredDirectories:", "    /// 存储入口")
program += section("    struct DirectoryRules {", "    /// 检测压缩代码")
program += section("    let watcherLock = NSLock()", "    /// 根据当前") + "}\n"
program += watcher
program += r"""
// 与真实回调使用相同队列、过滤及定时器，合成事件无需依赖操作系统的事件合并粒度。
extension ScreenMemoryFileIndexer {
    func inject(_ paths: [String]) { enqueueWatchedPaths(paths) }
    func dropped(_ directory: URL) {
        var flag = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        enqueueWatchedPaths([directory.path], flags: &flag)
    }
    func flushFixture() {
        watchDebounceWork?.cancel()
        watchDebounceWork = nil
        flushWatchedPaths()
    }
}
let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
let first = base.appendingPathComponent("first", isDirectory: true)
let second = base.appendingPathComponent("second", isDirectory: true)
for folder in [first, second] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
}
func save(_ name: String, in folder: URL) throws {
    try "sample".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
}
guard !ProcessInfo.processInfo.isLowPowerModeEnabled else {
    print("SKIP: low power mode disables background scans")
    exit(77)
}
let indexer = ScreenMemoryFileIndexer()
ScreenMemoryFileIndexer.customDirectories = [first]
indexer.startHotspotWatcher()
indexer.triggerBackgroundScanNow()
precondition(indexer.started.wait(timeout: .now() + 3) == .success)
let start = ProcessInfo.processInfo.systemUptime
try save("first.md", in: first)
precondition(indexer.store.wrote.wait(timeout: .now() + 9) == .success)
let elapsed = ProcessInfo.processInfo.systemUptime - start
ScreenMemoryFileIndexer.customDirectories = [second]
indexer.restartHotspotWatcher()
try save("old-folder.md", in: first)
try save("second.md", in: second)
precondition(indexer.store.wrote.wait(timeout: .now() + 9) == .success)
indexer.release.signal()
ScreenMemoryFileIndexer.customDirectories = []
indexer.restartHotspotWatcher()
precondition(indexer.fsEventStream == nil)
let files = indexer.watcherQueue.sync { indexer.store.files }
precondition(files == ["first.md", "second.md"])
print("PASS: save during blocked scan (seconds)", elapsed, "folder change, old folder excluded, empty stops stream")

let fixture = ScreenMemoryFileIndexer()
let old = first.appendingPathComponent("first.md").path
let current = second.appendingPathComponent("second.md").path
let noise = second.appendingPathComponent("metadata.bin").path
fixture.watcherQueue.sync {
    ScreenMemoryFileIndexer.customDirectories = [first, second]
    fixture.inject([noise, second.appendingPathComponent("node_modules/x.md").path])
    precondition(fixture.pendingWatchPaths.isEmpty && fixture.watchDebounceWork == nil)
    fixture.inject([old, current])
    let original = fixture.watchDebounceWork!
    for _ in 0..<500 {
        fixture.inject([current, noise])
        fixture.inject([noise])
        precondition(fixture.watchDebounceWork === original && !original.isCancelled)
    }
    precondition(fixture.pendingWatchPaths == Set([old, current]))
    ScreenMemoryFileIndexer.customDirectories = [second]
    fixture.flushFixture()
    fixture.inject([current])
    fixture.flushFixture()
    precondition(fixture.store.files == ["second.md"])
    precondition(fixture.watchDebounceWork == nil)
}
print("PASS: noise ignored, deadline preserved across repeated events, latest scope and unchanged file checked")

fixture.watcherQueue.sync {
    let missing = second.appendingPathComponent("removed.md").path
    let offline = second.appendingPathComponent("unavailable/document.md").path
    for path in [missing, offline] { fixture.store.metadata[path] = (1, 1) }
    fixture.inject([missing, offline])
    fixture.flushFixture()
    precondition(fixture.store.metadata[missing] == nil && fixture.store.metadata[offline] != nil)
}
print("PASS: deletion requires a reachable parent")

fixture.watcherQueue.sync {
    ScreenMemoryFileIndexer.customDirectories = [first, second]
    fixture.inject((0..<512).map { second.appendingPathComponent("file-\($0).md").path })
    fixture.inject([noise, second.appendingPathComponent("file-0.md").path])
    precondition(fixture.pendingWatchPaths.count == 512 && fixture.watchRecovery.work == nil)
    fixture.inject([current])
    let firstWork = fixture.watchRecovery.work!
    fixture.dropped(first)
    fixture.dropped(second)
    fixture.dropped(URL(fileURLWithPath: "/", isDirectory: true))
    precondition(fixture.watchRecovery.work === firstWork && fixture.pendingWatchPaths.count == 512)
    ScreenMemoryFileIndexer.customDirectories = [second]
}
precondition(fixture.repaired.wait(timeout: .now() + 6) == .success)
precondition(fixture.repairs == [[second.path]])
fixture.watcherQueue.sync {
    fixture.dropped(second)
    precondition(fixture.watchRecovery.nextAllowed > .now() + 240)
    precondition(fixture.watchRecovery.work != nil)
}
fixture.stopHotspotWatcher()
fixture.watcherQueue.sync {
    precondition(fixture.watchRecovery.work == nil && fixture.pendingWatchPaths.isEmpty)
}
print("PASS: 512-path cap, one scoped recovery, dropped-event handling, cooldown and cleanup")
"""

with tempfile.TemporaryDirectory() as temp:
    directory = Path(temp)
    swift = directory / "main.swift"
    binary = directory / "events"
    swift.write_text(program)
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", swift, "-o", binary], check=True)
    raise SystemExit(subprocess.run([binary, directory], timeout=32).returncode)
