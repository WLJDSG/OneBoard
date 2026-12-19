"""在临时目录检查文件索引候选；--benchmark 记录耗时、CPU 和峰值内存，--store 复用已构建的 GRDB 测试索引清理。"""
from pathlib import Path
import argparse
import os
import statistics
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = root / "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence"
services = source / "ScreenMemory/Services"
parser = argparse.ArgumentParser()
parser.add_argument("--benchmark", action="store_true")
parser.add_argument("--baseline", help="用指定 Git 版本的扫描代码对照，如 HEAD")
parser.add_argument("--store", action="store_true", help="使用插件 Release 构建的 GRDB 测试内存库")
parser.add_argument("--watcher", action="store_true", help="用慢扫描夹具检查监听队列延迟和重复请求合并")
args = parser.parse_args()


def read(path):
    if args.baseline:
        return subprocess.check_output(["git", "show", f"{args.baseline}:{path.relative_to(root)}"],
                                       cwd=root, text=True)
    return path.read_text()


def section(text, start, end):
    begin = text.index(start)
    return text[begin:text.index(end, begin)]


index = read(services / "ScreenMemoryFileIndexer.swift")
image = read(services / "ScreenMemoryImageIndex.swift")
support = read(source / "LocalIntelligencePluginSupport.swift")
# 只编译原实现的候选发现与过滤，不启动插件、数据库、Spotlight 或图像识别。
program = "import Foundation\n" + section(support, "struct ProcessRunResult:", "extension Notification.Name")
program += section(image, "enum ScreenMemoryImageIndex {", "    static func textRequest") + "}\n"
program += "enum ScreenMemoryFileIndexer {\n    static let isEnabled = true\n"
program += section(index, "    static let enabledDefaultsKey", "    /// 是否启用")
program += section(index, "    /// 路径过滤", "    // MARK: - 热点目录监听状态")
program += r"""
}
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let expected = Int(CommandLine.arguments[2])!
let start = ProcessInfo.processInfo.systemUptime
let files = ScreenMemoryFileIndexer.collectCandidates(in: [root, root.appendingPathComponent("资料")])
let elapsed = ProcessInfo.processInfo.systemUptime - start
let paths = files.map(\.path)
precondition(paths.count == expected && Set(paths).count == expected)
precondition(paths.first?.hasSuffix("/最新.MD") == true)
precondition(paths.last?.hasSuffix("/最早.txt") == true)
precondition(paths.contains { $0.hasSuffix("/资料/图片.PNG") })
precondition(paths.allSatisfy { $0.contains("/资料/") })
var usage = rusage()
getrusage(RUSAGE_SELF, &usage)
func ms(_ value: timeval) -> Double { Double(value.tv_sec) * 1000 + Double(value.tv_usec) / 1000 }
print(paths.count, elapsed * 1000, ms(usage.ru_utime) + ms(usage.ru_stime), Double(usage.ru_maxrss) / 1048576)
"""

if "struct CandidateList" in index:
    watcher = read(services / "ScreenMemoryFileIndexer+HotspotWatcher.swift")
    program += section(index, "enum ScreenMemoryFileIndexScopeMode", "/// 文件索引器")
    program += """
enum WebArchiveService { static let archiveDirectoryURL: URL? = nil }
extension ScreenMemoryFileIndexer {
    static let scopeMode = ScreenMemoryFileIndexScopeMode.custom
    static var customDirectories = [URL]()
"""
    program += section(index, "    static var configuredDirectories:", "    /// 存储入口")
    program += section(watcher, "    static func watchedDirectoriesForCurrentScope", "    func restartHotspotWatcher")
    program += """
}
for dirs in [[root], [root,root.appendingPathComponent("资料")], []] {
    ScreenMemoryFileIndexer.customDirectories = dirs
    precondition(ScreenMemoryFileIndexer.configuredDirectories == dirs)
    let observed = ScreenMemoryFileIndexer.watchedDirectoriesForCurrentScope()
    precondition(observed == dirs.map { $0.standardizedFileURL.path }.sorted())
}
"""
    program = program.replace('let files = ScreenMemoryFileIndexer.collectCandidates', 'let list = ScreenMemoryFileIndexer.collectCandidates')
    program = program.replace("let elapsed = ProcessInfo.", "let files = list.files\nprecondition(list.complete)\nlet elapsed = ProcessInfo.")
    program += r"""
let missing = ScreenMemoryFileIndexer.collectCandidates(in: [root.appendingPathComponent("missing")])
precondition(!missing.complete && missing.files.isEmpty)
let excluded = ScreenMemoryFileIndexer.collectCandidates(in: [root.appendingPathComponent("node_modules")])
precondition(excluded.files.isEmpty)
var rules: ScreenMemoryFileIndexer.DirectoryRules?
for path in ["资料/note.md", "keychains/note.md", "资料/backup-code.txt", "data/document.js",
             "资料/other.txt", "old/DerivedData/x.md", "old/.git/x.txt", "资料/item.min.js", "Assets.xcassets/test.jpg"] {
    let url = root.appendingPathComponent(path)
    let skip = ScreenMemoryFileIndexer.shouldExcludeFile(url: url, previous: &rules)
    precondition(skip == (path != "资料/note.md" && path != "资料/other.txt"))
    precondition(skip == ScreenMemoryFileIndexer.shouldExcludeFile(url: url))
}
"""

if "static func idleScanDelay" in index:
    program += r"""
func delay(_ count: Int, _ images: Int, _ attempts: Int, _ complete: Bool = true) -> TimeInterval {
    ScreenMemoryFileIndexer.idleScanDelay(indexed: count, limit: 64, images: images, attempts: attempts,
                                         imageLimit: 21, complete: complete)
}
precondition(delay(64,0,0) == 0 && delay(0,21,21) == 0)
precondition(delay(0,0,0) == 1800 && delay(0,0,21) == 60 && delay(0,0,0,false) == 60)
var retries = ScreenMemoryFileIndexer.ImageRetryWindow()
for i in 0..<24 { retries.record("pic-\(i)", modified: 1, now: 0) }
let next = (0...24).first { !retries.shouldWait("pic-\($0)", modified: 1) }
precondition(next == 24 && !retries.shouldWait("pic-0", modified: 2))
retries.expire(at: 1800)
precondition(!retries.shouldWait("pic-0", modified: 1))
for i in 0...512 { retries.record("pic-\(i)", modified: 1, now: Double(i)) }
precondition(!retries.shouldWait("pic-0", modified: 1) && retries.shouldWait("pic-512", modified: 1))
"""

if "struct FileRetryWindow" in index:
    program = program.replace("ScreenMemoryFileIndexer.ImageRetryWindow", "ScreenMemoryFileIndexer.FileRetryWindow")

if "struct ScanBudget" in index:
    program += r"""
typealias Index = ScreenMemoryFileIndexer
let budget = Index.ScanBudget(network: true)
precondition(budget.delay(cpuSeconds: 0.002, elapsed: 0.05) == 0) // 等待网络时不额外停顿
precondition(budget.delay(cpuSeconds: 0.002, elapsed: 0.01) > 0.029)
precondition(budget.delay(cpuSeconds: 2, elapsed: 0.01) <= 0.08)
let cancelled = Index.collectCandidates(in: [root], shouldYield: { true })
precondition(!cancelled.complete && cancelled.files.isEmpty)
var schedule = Index.IdleSchedule()
let scope = Index.IdleSchedule.Scope(local: [root], network: [root.appendingPathComponent("nas")],
                                     spotlight: false, includeCode: false)
precondition(schedule.due(scope: scope, now: 1, idleOnly: true) == (true, true))
schedule.local = 1800
schedule.network = 60
precondition(schedule.due(scope: scope, now: 20, idleOnly: true) == (false, false))
precondition(schedule.due(scope: scope, now: 60, idleOnly: true) == (false, true))
schedule.local = 80
schedule.network = 1800
precondition(schedule.due(scope: scope, now: 90, idleOnly: true) == (true, false))
let changed = Index.IdleSchedule.Scope(local: [], network: scope.network, spotlight: false, includeCode: true)
precondition(schedule.due(scope: changed, now: 91, idleOnly: true) == (true, true))
schedule.local = 1900
schedule.network = 1900
precondition(schedule.due(scope: changed, now: 92, idleOnly: false) == (true, true))
for path in ["backup_code.txt","mnemonic.txt","private-key.md","地球/Seed_PHRASE.md","secret_KEY.txt",
             "a.git/ok.md","home/MyPods/a.md","folder/99-系统管理/a.md","System Volume Information/x.md",
             "images/Thumbnails/x.jpg","资源/App.imageset/a.png","Resources/sCripts/post.md","DATA/document.js.tmp/x.md"] {
    precondition(Index.shouldExcludeFile(url: root.appendingPathComponent(path)), path)
}
for path in ["地球/笔记-1.md","My Documents/LibraryBook/notes.md","Thumbnails/readme.txt","data/documentation.md"] {
    precondition(!Index.shouldExcludeFile(url: root.appendingPathComponent(path)), path)
}
"""

if args.watcher:
    watcher = read(services / "ScreenMemoryFileIndexer+HotspotWatcher.swift")
    program += r"""
struct AppLogger {
    static let shared = AppLogger()
    func info(_ text: String) {}
    func error(_ text: String) { fatalError(text) }
}
final class ScanFixture: @unchecked Sendable {
    static let isEnabled = true
    let watcherQueue = DispatchQueue(label: "fixture.events", qos: .utility)
    let started = DispatchSemaphore(value: 0)
    var calls = [Int]()
    func scanIncremental(limit: Int, fullList: Bool) throws -> Int {
        calls.append(limit)
        if calls.count == 1 {
            started.signal()
            Thread.sleep(forTimeInterval: 0.25)
        }
        return 0
    }
"""
    program += section(watcher, "    private static let periodicScanLock", "    private func enqueueWatchedPaths")
    drain = "Self.backgroundScanQueue.sync {}" if "backgroundScanQueue" in watcher else "watcherQueue.sync {}"
    program += "    func drain() { " + drain + " }\n"
    program += r"""
}
let fixture = ScanFixture()
fixture.triggerBackgroundScanNow(limit: 96)
precondition(fixture.started.wait(timeout: .now() + 3) == .success)
for n in (1...32).reversed() { fixture.triggerBackgroundScanNow(limit: n) }
let startWait = ProcessInfo.processInfo.systemUptime
fixture.watcherQueue.sync {}
let latency = (ProcessInfo.processInfo.systemUptime - startWait) * 1000
fixture.drain()
print("watcher queue ms", latency, "scan calls", fixture.calls.count)
"""
    if "backgroundScanQueue" in watcher:
        program += "precondition(latency < 200 && fixture.calls == [96, 32])\n"

if args.store:
    store = read(services / "ScreenMemoryStore+FileIndex.swift")
    models = read(services.parent / "Models/ScreenMemoryModels.swift")
    program += "import GRDB\n"
    program += section(models, "struct ScreenMemoryFileIndexSummary", "struct ScreenMemoryParsedQuery")
    program += """
struct ScreenMemoryStore {
    let queue: DatabaseQueue
    func dbProvider() throws -> any DatabaseWriter { queue }
    static func notifyChange() {}
"""
    program += section(store, "    func indexedMetadata", "    func fileFrameExists")
    program += section(store, "    struct FileIndexSnapshot", "    /// 写入/更新文件分块")
    program += section(store, "    private func pruneFileFrames", "    func indexedFilesSummaryAsync")
    program += r'''
}
let queue = try DatabaseQueue()
let store = ScreenMemoryStore(queue: queue)
try queue.write { db in
    try db.execute(sql: """
        CREATE TABLE screen_memory_frames (id TEXT PRIMARY KEY, urlOrPath TEXT, sourceType INTEGER, capturedAt REAL);
        CREATE TABLE screen_memory_fts (frameId TEXT);
        CREATE TABLE screen_memory_vectors (frameId TEXT);
        CREATE TABLE memory_entities (frameId TEXT);
        """)
    for i in 0..<409 {
        let paths = ["/docs/book.md", "/docs/book.md", "/docs/photo.PNG", "/nas/old.txt", "/docs/script.js",
                     "/docs/missing.txt", "/nas-other/file.txt", "/docs/keep.txt"]
        let path = i < paths.count ? paths[i] : "/docs/recovery-key-\(i).txt"
        try db.execute(sql: "INSERT INTO screen_memory_frames VALUES (?,?,?,?)",
                       arguments: [String(i), path, i == 7 ? 0 : 1, Double(i)])
        for table in ["screen_memory_fts","screen_memory_vectors","memory_entities"] {
            try db.execute(sql: "INSERT INTO \(table) VALUES (?)", arguments: [String(i)])
        }
    }
}
let metadata = try store.indexedMetadata(paths: ["/docs/book.md","/docs/photo.PNG"])
precondition(metadata["/docs/book.md"]?.time == 1 && metadata["/docs/book.md"]?.count == 2)
try queue.write { db in
    let prior = ScreenMemoryStore.FileIndexSnapshot(modifiedAt: metadata["/docs/book.md"]?.time)
    let absent = ScreenMemoryStore.FileIndexSnapshot(modifiedAt: nil)
    let initial = try prior.matches(db, path: "/docs/book.md")
    let missing = try absent.matches(db, path: "/docs/new.md")
    try db.execute(sql: "UPDATE screen_memory_frames SET capturedAt=33 WHERE id='1'")
    let stale = try prior.matches(db, path: "/docs/book.md")
    let inserted = try absent.matches(db, path: "/docs/book.md")
    let deleted = try prior.matches(db, path: "/docs/new.md")
    precondition(initial && missing && !stale && !inserted && !deleted)
}
let removed = try store.pruneExcludedFileFrames(includeCodeFiles: false, documentExtensions: ScreenMemoryFileIndexer.documentExtensions)
precondition(removed == 402)
let deleted = try store.pruneFileIndex(validPaths: ["/docs/photo.PNG", "/docs/book.md"], preservingPrefixes: ["/nas"])
precondition(deleted == 2)
let summary = try store.indexedFilesSummary()
precondition(summary.totalFiles == 3 && summary.totalChunks == 4 && summary.latestModifiedAt == 33)
precondition(Set(summary.extensionCounts.map(\.ext)) == ["txt", "png", "md"])
try queue.read { db in
    for table in ["screen_memory_fts","screen_memory_vectors","memory_entities","screen_memory_frames"] {
        let field = table == "screen_memory_frames" ? "id" : "frameId"
        let remaining = try String.fetchAll(db, sql: "SELECT \(field) FROM \(table) ORDER BY 1")
        precondition(remaining == ["0","1","2","3","7"])
    }
}
print("GRDB checks passed")
'''
    if "static func deleteFileFrames" in store:
        program += r"""
try queue.write { db in
    let empty = try ScreenMemoryStore.deleteFileFrames(db, paths: [])
    let absent = try ScreenMemoryStore.deleteFileFrames(db, paths: ["/docs/absent.md"])
    let multi = try ScreenMemoryStore.deleteFileFrames(db, paths: ["/docs/book.md", "/docs/keep.txt"])
    precondition(empty == 0 && absent == 0 && multi == 2)
    let remain = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM screen_memory_frames WHERE sourceType = 0")
    precondition(remain == 1)
}
"""

with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    swift = folder / "main.swift"
    swift.write_text(program)
    binary = folder / "check"
    flags = []
    if args.store:
        lib = root / ".build-work/local-intelligence-swiftpm/release"
        sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
        flags = ["-sdk", sdk, "-I", lib, "-I", lib.parent / "checkouts/GRDB.swift/Sources/CSQLite", lib / "GRDB.o", "-lsqlite3"]
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-O", "-j", "4", swift, *flags, "-o", binary], check=True)
    tree = folder / "fixture"
    for path in ["资料/最新.MD", "资料/最早.txt", "资料/图片.PNG", "node_modules/notes.md", "target/tmp.md",
                 "dist/page.md", "out/archive.txt", "resources/scripts/code.txt", "secrets.json", "recovery-key.txt",
                 "Photos.xcassets/a.png", "keychains/password.md", ".hidden.md", "跳过.bin"]:
        item = tree / path
        item.parent.mkdir(exist_ok=True, parents=True)
        item.write_text("fixture")
    (tree / "empty.txt").touch()
    os.utime(tree / "资料/最新.MD", (2000000000, 2000000000))
    os.utime(tree / "资料/最早.txt", (1000000000, 1000000000))
    n = 12000 if args.benchmark else 20
    for i in range(n):
        for category in ("资料", "target"):
            parent = tree / category / f"group-{i // 100}"
            if i % 100 == 0:
                parent.mkdir()
            (parent / f"file-{i}.md").write_text("fixture")
    samples = []
    for i in range(6 if args.benchmark else 1):
        output = subprocess.check_output([binary, tree, str(n + 3)], text=True, timeout=60)
        print(output.strip(), flush=True)
        samples.append([float(x) for x in output.splitlines()[0].split()[1:]])
    if args.benchmark:
        print("median (5 warm runs) wall_ms cpu_ms maxrss_MiB", *map(statistics.median, zip(*samples[1:])))
