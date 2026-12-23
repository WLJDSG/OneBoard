"""临时目录运行增量扫描。--benchmark 取五次热运行中位数，--baseline-dir 可指定对照版本仓库根目录，--paced 保留后台遍历限速。"""
import argparse
import os
from pathlib import Path
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SERVICES = Path("Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services")


def part(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]


def program(base, paced, deep=False):
    services = base / SERVICES
    if not services.is_dir():
        services = base / "Sources/LocalIntelligence/ScreenMemory/Services"
    src = (services / "ScreenMemoryFileIndexer.swift").read_text()
    image = (services / "ScreenMemoryImageIndex.swift").read_text()
    # 只摘录扫描、调度和目录枚举。禁用真实偏好、用户目录扩展、Spotlight、数据库及识别器。
    code = part(image, "enum ScreenMemoryImageIndex {", "    static func textRequest") + "}\n"
    code += FIXTURE
    code += part(src, "    static let enabledDefaultsKey", "    /// 是否启用")
    code += part(src, "    private let scanLock", "    private let imageLock")
    code += part(src, "    /// 路径过滤", "    private static func expandPrioritizedRoots")
    start = "    struct ScanBudget" if "struct ScanBudget" in src else "    private static func enumerateCandidates"
    code += part(src, start, "    // MARK: - 热点目录监听状态")
    code = code.replace("UserDefaults.standard", "Preferences.shared")
    code = code.replace("ProcessInfo.processInfo.systemUptime", "FixtureClock.now")
    if not paced:
        code = code.replace("budget.pace()", "_ = budget").replace("var budget =", "let budget =")
    assert "UserDefaults" not in code and "homeDirectoryForCurrentUser" not in code
    priority = PRIORITY_CHECK if "private let priorityLock" in src else ""
    checks = DEEP_CHECKS if deep else CHECKS + priority
    return "import Foundation\nimport Combine\nimport CryptoKit\n" + code + "}\n" + checks


FIXTURE = r"""
func usage() -> (Double, Double) {
    var r = rusage()
    getrusage(RUSAGE_SELF, &r)
    func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
    return (ms(r.ru_utime) + ms(r.ru_stime), Double(r.ru_maxrss) / 1048576)
}
enum FixtureClock { static var now: TimeInterval = 100_000 }
enum WebArchiveService { static let archiveDirectoryURL: URL? = nil }
final class Preferences {
    static let shared = Preferences()
    var data = [String: Any]()
    func bool(forKey k: String) -> Bool { data[k] as? Bool ?? false }
    func stringArray(forKey k: String) -> [String]? { data[k] as? [String] }
    func object(forKey k: String) -> Any? { data[k] }
    func set(_ value: Any, forKey k: String) { data[k] = value }
}
final class ScreenMemoryStore {
    struct FileIndexSnapshot { let modifiedAt: Double? }
    static func fileFrameID(path: String) -> String { path }
    var rows = [String: Double]()
    var requests = [Int]()
    var writes = [String]()
    var cleanups = 0
    var onRead: (() -> Void)?
    func indexedPresentationIDs() throws -> Set<String> { [] }
    func indexedMetadata(paths: [String]) throws -> [String: (time: Double, count: Int)] {
        onRead?()
        requests.append(paths.count)
        var matches = [String: (time: Double, count: Int)]()
        for path in paths { if let t = rows[path] { matches[path] = (t, path.hasSuffix(".pdf") ? 16 : 1) } }
        return matches
    }
    func saveFileChunks(path: String, fileName: String, modifiedAt: Double, chunks: [String],
                        snapshot: FileIndexSnapshot) throws -> Bool {
        precondition(snapshot.modifiedAt == rows[path] && !chunks.isEmpty)
        precondition(rows[path] != modifiedAt || path.hasSuffix(".pdf"))
        rows[path] = modifiedAt
        writes.append(path)
        return true
    }
    func pruneFileIndex(validPaths: Set<String>, preservingPrefixes: Set<String>) throws {
        rows = rows.filter { path, _ in
            validPaths.contains(path) || preservingPrefixes.contains { path.hasPrefix($0 + "/") }
        }
    }
    func pruneExcludedFileFrames(includeCodeFiles: Bool, documentExtensions: Set<String>) throws -> Int {
        cleanups += 1
        return 0
    }
}
final class ScreenMemoryFileIndexer {
    enum Mode { case custom, fullHome }
    static let scopeMode = Mode.custom, isEnabled = true
    static var configuredDirectories = [URL](), networkDirectories = [URL]()
    static func isNetworkDirectoryOnline(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    @discardableResult static func attemptRemountOfflineNetworkDirectories() -> Int { 0 }
    static func captureRemountURL(for url: URL) {}
    static func expandPrioritizedRoots(_ roots: [URL]) -> [URL] { roots }
    static func appendSpotlight(in roots: [URL], seen: inout Set<String>, result: inout CandidateList) {
        fatalError("Spotlight must not run")
    }
    static func extractText(from file: URL) -> String? {
        precondition(!file.lastPathComponent.hasPrefix("same"), "Unchanged document was extracted")
        return file.lastPathComponent
    }
    static func chunkText(_ text: String, maxChunks: Int) -> [String] { [text] }
    let store = ScreenMemoryStore()
    let canAnalyzeImages = true
    func indexImage(_ file: URL, modifiedAt: Double, snapshot: ScreenMemoryStore.FileIndexSnapshot) throws -> Bool {
        precondition(!file.lastPathComponent.hasPrefix("same"), "Unchanged image was analyzed")
        return try store.saveFileChunks(path: file.path, fileName: file.lastPathComponent,
                                       modifiedAt: modifiedAt, chunks: ["image"], snapshot: snapshot)
    }
"""

CHECKS = r"""
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let current = CommandLine.arguments[2] == "current"
let local = root.appendingPathComponent("local"), nas = root.appendingPathComponent("nas")
let missing = root.appendingPathComponent("offline")
ScreenMemoryFileIndexer.configuredDirectories = [local]
ScreenMemoryFileIndexer.networkDirectories = [nas, missing]
let indexer = ScreenMemoryFileIndexer(), store = indexer.store
for name in try FileManager.default.contentsOfDirectory(atPath: local.path) where name.hasPrefix("same") {
    store.rows[local.appendingPathComponent(name).path] = 1_700_000_000
}
let existing = store.rows.count
let stale = local.appendingPathComponent("gone.md").path
let offline = missing.appendingPathComponent("retained.md").path
store.rows[stale] = 1
store.rows[offline] = 1
func scan(_ expected: Int, full: Bool = false, report: String? = nil) throws {
    store.requests.removeAll()
    let before = usage().0, start = ProcessInfo.processInfo.systemUptime
    let count = try indexer.scanIncremental(limit: full ? 2000 : 12, fullList: full, idlePass: !full)
    let elapsed = ProcessInfo.processInfo.systemUptime - start, after = usage()
    let peak = store.requests.max() ?? 0
    precondition(count == expected && !indexer.scanning.value, "Unexpected scan count \(count)")
    precondition(!current || peak <= 400, "Oversized metadata query")
    if let report { print(report, elapsed * 1000, after.0 - before, after.1, store.requests.reduce(0,+), peak) }
}
try scan(16, report: "idle")
for url in [local, nas] {
    let saved = store.writes.filter { $0.hasPrefix(url.path + "/") }
    precondition(saved.count == 8 && saved.filter { $0.hasSuffix(".png") }.count == 2)
}
precondition(store.rows[stale] != nil && store.rows[offline] != nil)
try scan(14)
precondition(Set(store.writes).count == 30 && store.writes.count == 30)
if current { precondition(store.cleanups == 1) }
try scan(0, full: true, report: "manual")
precondition(store.requests.reduce(0,+) == existing + 30)
precondition(store.rows[stale] == nil && store.rows[offline] != nil && store.rows.count == existing + 31)
let cleanupCount = store.cleanups
try scan(0)
precondition(store.requests.isEmpty && store.cleanups == cleanupCount, "Idle delay was ignored")
if current {
    FixtureClock.now += 61
    try scan(0)
    precondition(store.requests.reduce(0,+) == 11, "Offline retry rescanned the completed local directory")
    try scan(0)
    precondition(store.requests.isEmpty)
    // 模拟旧提取器和新提取器都恰好生成 16 块的 PDF。一次修复后，未变文件不占用下一批额度。
    let directory = root.appendingPathComponent("repair")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    ScreenMemoryFileIndexer.configuredDirectories = [directory]
    ScreenMemoryFileIndexer.networkDirectories = []
    let repair = directory.appendingPathComponent("legacy.pdf")
    try Data("fixture".utf8).write(to: repair)
    let mtime = try repair.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
    store.rows[repair.path] = mtime.timeIntervalSince1970
    Preferences.shared.set(false, forKey: "screenMemoryFileIndex.pdfRescanV2Done")
    let repaired = try indexer.scanIncremental(limit: 12)
    let repeatPass = try indexer.scanIncremental(limit: 12)
    precondition(repaired == 1 && repeatPass == 0)
    try FileManager.default.setAttributes([.modificationDate: mtime.addingTimeInterval(5)], ofItemAtPath: repair.path)
    let changed = try indexer.scanIncremental(limit: 12)
    precondition(changed == 1)

    // 回归：超过旧版 4,000 NAS 上限的文档仍可被发现与入库，多 NAS 卷按轮次轮转且元数据批次 <= 400。
    let nasA = root.appendingPathComponent("nasA", isDirectory: true)
    let nasB = root.appendingPathComponent("nasB", isDirectory: true)
    try FileManager.default.createDirectory(at: nasA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: nasB, withIntermediateDirectories: true)
    let oldStamp = Date(timeIntervalSince1970: 1_700_000_000)
    let newStamp = Date(timeIntervalSince1970: 1_800_000_000)
    for i in 0..<4100 {
        let p = nasA.appendingPathComponent("same-\(i).md")
        try Data("a".utf8).write(to: p)
        try FileManager.default.setAttributes([.modificationDate: oldStamp], ofItemAtPath: p.path)
        store.rows[p.path] = oldStamp.timeIntervalSince1970
    }
    let nasANew = ["z-new-1.md", "z-new-2.md"].map { nasA.appendingPathComponent($0) }
    let nasBNew = ["b-new-1.md", "b-new-2.md"].map { nasB.appendingPathComponent($0) }
    for p in nasANew + nasBNew {
        try Data("new".utf8).write(to: p)
        try FileManager.default.setAttributes([.modificationDate: newStamp], ofItemAtPath: p.path)
    }
    ScreenMemoryFileIndexer.configuredDirectories = []
    ScreenMemoryFileIndexer.networkDirectories = [nasA, nasB]
    store.writes.removeAll()
    store.requests.removeAll()
    let pass1 = try indexer.scanIncremental(limit: 2)
    let peak1 = store.requests.max() ?? 0
    precondition(pass1 == 2 && peak1 <= 400, "NAS pass1 expected 2 writes and peak<=400, got \(pass1) / \(peak1)")
    store.requests.removeAll()
    let pass2 = try indexer.scanIncremental(limit: 2)
    let peak2 = store.requests.max() ?? 0
    precondition(pass2 == 2 && peak2 <= 400, "NAS pass2 expected 2 writes and peak<=400, got \(pass2) / \(peak2)")
    let writtenSet = Set(store.writes)
    precondition(nasANew.allSatisfy { writtenSet.contains($0.path) }, "NAS A new docs beyond 4000 were truncated")
    precondition(nasBNew.allSatisfy { writtenSet.contains($0.path) }, "NAS B new docs were not reached via rotation")
}
"""


PRIORITY_CHECK = r"""
// 在首批读取处让后台任务停住，确认显式请求能让它在后续批次前交还锁。
extension ScreenMemoryFileIndexer {
    var manualWaiting: Bool { priorityLock.withLock { waitingRequests > 0 } }
}
let firstRead = DispatchSemaphore(value: 0)
let resumeRead = DispatchSemaphore(value: 0)
let backgroundDone = DispatchSemaphore(value: 0)
let manualDone = DispatchSemaphore(value: 0)
store.onRead = {
    store.onRead = nil
    firstRead.signal()
    precondition(resumeRead.wait(timeout: .now() + 5) == .success)
}
let beforeCleanup = store.cleanups
DispatchQueue.global(qos: .utility).async {
    defer { backgroundDone.signal() }
    do { _ = try indexer.scanIncremental(limit: 12) }
    catch is CancellationError {}
    catch { fatalError("Background scan failed") }
}
precondition(firstRead.wait(timeout: .now() + 5) == .success)
DispatchQueue.global(qos: .userInitiated).async {
    defer { manualDone.signal() }
    _ = try! indexer.scanIncremental(limit: 2000, fullList: true)
}
let deadline = DispatchTime.now() + 3
while !indexer.manualWaiting && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.002) }
precondition(indexer.manualWaiting)
resumeRead.signal()
precondition(backgroundDone.wait(timeout: .now() + 5) == .success)
precondition(manualDone.wait(timeout: .now() + 5) == .success)
precondition(!indexer.scanning.value && store.cleanups == beforeCleanup + 1)
"""


DEEP_CHECKS = r"""
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let tree = folder.appendingPathComponent("deep-tree")
let roots = ["", "nested", ".hidden/chosen", "Example.app/Contents/chosen", "blocked/target/sub",
             "Icons.imageset", "nested"].map { tree.appendingPathComponent($0, isDirectory: true) }
let before = usage().0, start = ProcessInfo.processInfo.systemUptime
let found = ScreenMemoryFileIndexer.collectCandidates(in: roots)
let elapsed = ProcessInfo.processInfo.systemUptime - start, after = usage()
let expected = try String(contentsOf: folder.appendingPathComponent("expected"), encoding: .utf8)
    .split(separator: "\n").map(String.init)
let paths = Set(found.files.map { $0.path.components(separatedBy: "/deep-tree/").last! })
precondition(found.complete && found.files.count == paths.count)
precondition(paths == Set(expected), "Unexpected paths: \(paths.symmetricDifference(expected).prefix(5))")
print("deep", elapsed * 1000, after.0 - before, after.1, paths.count)
"""


def make_deep_tree(folder, benchmark):
    stem = "文档/Projects/Archive/" * 8
    deep = "level/" * 68
    included = [
        "top.md", "nested/child.md", ".hidden/chosen/explicit.md", "Example.app/Contents/chosen/inside.md",
        "Icons.imageset/note.md", "Thumbnails/group/notes.md", "Thumbnails2/group/pic.png",
        "Resources/Other/Scripts/ok.md", "Data/nested/document.js.md", "Data2/document.js.md",
        "myPodsExtra/ok.txt", "first/Thumbnails/preserve.txt", "second/allowed.PNG", deep + "ok.md",
    ]
    excluded = [
        ".hidden/ignored.md", "Example.app/Contents/ignored.md", "blocked/target/sub/secret.md",
        "MYpods/hidden.md", "dir/DerivedData/drop.md", "dir/a.git/code.md", "Icons.imageset/icon.png",
        "Thumbnails/group/pic.png", "__snapshots__/nested/sub/pic.PNG", "ReSources/SCRIPTs/skip.md",
        "Data/DOCUMENT.jsFolder/skip.md", "DATA/document.js.md", "nested/private-key.txt",
        "first/Thumbnails/deep/image.png", deep + "keychains/secret.md", deep + "Thumbnails/skip.png",
    ]
    included += [f"{stem}group-{i // 32}/child-{i}/page.md" for i in range(3200 if benchmark else 64)]
    for relative in included + excluded:
        path = folder / "deep-tree" / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"fixture")
    (folder / "expected").write_text("\n".join(included))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--benchmark", action="store_true")
    parser.add_argument("--paced", action="store_true")
    parser.add_argument("--deep", action="store_true", help="检查深层目录、排除规则和嵌套根，单独计时枚举")
    parser.add_argument("--baseline-dir", type=Path, help="对照版本的仓库根目录或本地智能插件目录")
    args = parser.parse_args()
    builds = [("current", ROOT)]
    if args.baseline_dir:
        builds.insert(0, ("baseline", args.baseline_dir.resolve()))
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp).resolve()
        if args.deep:
            make_deep_tree(folder, args.benchmark)
        for name, docs, images in ([] if args.deep else [("local", 14, 5), ("nas", 8, 3)]):
            directory = folder / name
            directory.mkdir()
            files = [f"new-{i}.md" for i in range(docs)] + [f"new-{i}.png" for i in range(images)]
            if name == "local":
                files += [f"same-{i}.md" for i in range(12000 if args.benchmark else 1200)] + ["same.png"]
            for filename in files:
                item = directory / filename
                item.write_bytes(b"fixture")
                stamp = 1700000000 if filename.startswith("same") else 1800000000
                os.utime(item, (stamp, stamp))
        for label, base in builds:
            swift, binary = folder / "main.swift", folder / "scan"
            swift.write_text(program(base, args.paced, args.deep))
            subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-O", "-j", "4", swift, "-o", binary],
                           check=True, timeout=120)
            samples = {"deep": []} if args.deep else {"idle": [], "manual": []}
            for _ in range(6 if args.benchmark else 1):
                result = subprocess.check_output([binary, folder, label], text=True, timeout=90)
                for line in result.splitlines():
                    phase, *metrics = line.split()
                    samples[phase].append(list(map(float, metrics)))
            for phase, runs in samples.items():
                print(label, phase, "paced" if args.paced and not args.deep else "unpaced",
                      "median wall_ms cpu_ms maxrss_MiB", "files" if args.deep else "paths max_query",
                      *[round(statistics.median(col), 3) for col in zip(*(runs[1:] or runs))], flush=True)


if __name__ == "__main__":
    main()
