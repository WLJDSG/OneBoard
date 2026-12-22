"""以临时目录、合成位图和可暂停的识别桩验证真实采集调度、计费与停启隔离。"""
import platform
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SERVICES = ROOT / "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services"


# 不链接 AppKit 或 ScreenCaptureKit。权限、偏好、显示器、输入、数据库和识别引擎均使用进程内夹具。
STUBS = r"""
import CoreFoundation
import CoreGraphics
import Foundation

struct UserDefaults {
    static let standard = UserDefaults()
    func integer(forKey key: String) -> Int { key == "screenMemory.dailyBudgetMB" ? 10 : 1 }
    func object(forKey key: String) -> Any? { false }
    func double(forKey key: String) -> Double { 60 }
}
struct ProcessInfo {
    static let processInfo = ProcessInfo()
    enum ThermalState { case nominal, critical }
    let thermalState = ThermalState.nominal
    let isLowPowerModeEnabled = false
}
struct NSWorkspace {
    static let shared = NSWorkspace()
    static let didActivateApplicationNotification = Notification.Name("fixture.activated")
    let notificationCenter = NotificationCenter()
}
struct PermissionManager {
    static let shared = PermissionManager()
    let hasScreenRecordingPermission = true
}
enum IntelligenceServices {
    static var memory = false
}
struct AppLogger {
    static let shared = AppLogger()
    func info(_ text: String) {}
}
struct SCShareableContent {
    struct Display { let displayID: CGDirectDisplayID = 1, width = 640, height = 480 }
    let displays = [Display()]
    @MainActor static var waiting: CheckedContinuation<Void, Never>?
    @MainActor static func excludingDesktopWindows(_ excluded: Bool, onScreenWindowsOnly: Bool) async throws -> Self {
        await withCheckedContinuation { waiting = $0 }
        return Self()
    }
}
struct SCContentFilter {
    init(display: SCShareableContent.Display, excludingWindows: [Int]) {}
}
enum PerceptualHash64 {
    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let mib = 1_048_576
final class ScreenMemoryStore: @unchecked Sendable {
    static let shared = ScreenMemoryStore()
    static var scans = 0 // 仅读写于 storageQueue
    static var framesDirectory: URL {
        dispatchPrecondition(condition: .notOnQueue(.main))
        scans += 1
        return folder
    }
    private let lock = NSLock()
    private var statuses: [String] = []
    var recorded: [String] { lock.withLock { statuses } }
    func updateFrameOCR(frameID: String, ocrText: String?, status: Int, embedding: Data?) throws {
        dispatchPrecondition(condition: .notOnQueue(.main))
        if status == 1 { precondition(ocrText == "frame-\(frameID)") }
        if status == 3 { precondition(ocrText == nil && embedding == nil) }
        lock.withLock { statuses.append("\(frameID):\(status)") }
    }
    func recentOCRTexts(limit: Int, excluding: String) throws -> [String] {
        precondition(limit == 20)
        return ["frame-6"]
    }
    func saveModelVector(frameID: String, vector: [Float]) throws { fatalError("Unexpected model vector") }
    func pruneExpired(retentionDays: Int, sessionRetentionDays: Int) throws {}
}
struct ScreenMemoryVisionOCR {
    static let analyzer = ScreenMemoryVisionOCR()
    enum Failure: Error { case synthetic }
    func recognizeFrame(_ image: CGImage) throws -> String {
        dispatchPrecondition(condition: .notOnQueue(.main))
        if image.width == 4 { throw Failure.synthetic }
        return image.width == 5 ? " " : " frame-\(image.width)\n"
    }
}
enum ScreenMemoryTextIndex {
    static func isRedundant(_ text: String, in recent: [String]) -> Bool { recent.contains(text) }
}
enum LightweightTextEmbedder {
    static func embed(_ text: String) -> Data? { Data(text.utf8) }
}
actor ScreenMemorySemanticEmbedder {
    static let shared = ScreenMemorySemanticEmbedder()
    var isAvailable: Bool { true }
    private var gate: CheckedContinuation<Void, Never>?
    var blocked: Bool { gate != nil }
    func release() { gate?.resume(); gate = nil }
    func embed(_ text: String) async -> [Float]? {
        if text.hasSuffix("frame-1") { await withCheckedContinuation { gate = $0 } }
        return nil
    }
}
func synthetic(_ width: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return context.makeImage()!
}

@MainActor
final class ScreenMemoryCaptureScheduler {
    var isEnabled = true
    var isPaused = false
    var admitted = 0
    func installInputMonitor() { fatalError("Fixture disabled input monitoring") }
    func teardownInputTap() {}
    private func captureThumbnailHashes(generation: UInt64) async -> [CGDirectDisplayID: UInt64]? {
        _ = try? await currentFilters(maxAge: 30, generation: generation)
        // 故意返回过期结果，要求 probeOnce 自己再次判断代次。
        return [1: 123]
    }
    private nonisolated static func writeFrame(cgImage: CGImage, to url: URL, quality: CGFloat) -> (ok: Bool, encrypted: Bool) {
        dispatchPrecondition(condition: .onQueue(storageQueue))
        if quality < 0 { return (false, false) }
        try! Data(repeating: 12, count: 5 * mib).write(to: url)
        return (true, true)
    }
"""


CHECKS = r"""
    private static func accounting() -> [Int64] {
        storageQueue.sync { [writtenTodayBytes, cachedDirectoryBytes, Int64(ScreenMemoryStore.scans)] }
    }

    private static func checkBudget(_ expected: Bool) async {
        let allowed = await passesStorageGate()
        precondition(allowed == expected, "Wrong storage gate")
    }

    private func checkStorage() async {
        let image = synthetic(1)
        startIfPermitted()
        await Self.checkBudget(true)
        precondition(Self.accounting() == [0, 7, 1], "Startup and first capture must share the baseline")
        let failed = await Self.storeFrame(image, to: folder.appendingPathComponent("failed"), quality: -1)
        precondition(!failed.ok && Self.accounting() == [0, 7, 1])
        for n in 1...2 {
            let saved = await Self.storeFrame(image, to: folder.appendingPathComponent("frame-\(n)"), quality: 0.55)
            precondition(saved.ok && saved.encrypted)
            let total = Int64(n * 5 * mib)
            precondition(Self.accounting() == [total, total + 7, 1])
            await Self.checkBudget(n == 1)
        }
        restartIfPermitted()
        await Self.checkBudget(false)
        precondition(Self.accounting() == [10 * 1_048_576, 10 * 1_048_576 + 7, 2], "Restart reset today's budget")
        Self.storageQueue.sync { Self.writeDayStamp = "yesterday" }
        await Self.checkBudget(true)
        precondition(Self.accounting() == [0, 10 * 1_048_576 + 7, 3])
        Self.storageQueue.sync { Self.cachedDirectoryBytes = 1_073_741_824 }
        await Self.checkBudget(false)
        Self.refreshDirectoryBytes()
        await Self.checkBudget(true)
        print("PASS: background accounting, failed write, daily and hard limits, same-day restart, next day")
    }

    private func checkGeneration() async throws {
        let old = captureGeneration
        let probe = Task { await self.probeOnce(generation: old) }
        while SCShareableContent.waiting == nil { try await Task.sleep(nanoseconds: 1_000_000) }
        stop()
        precondition(!isActive(old) && probeTimer == nil && pruneTimer == nil)
        scheduleNextProbe(interval: 1, generation: old)
        precondition(probeTimer == nil)
        startIfPermitted()
        let replacement = probeTimer
        precondition(replacement != nil && isActive(captureGeneration) && !isActive(old))
        SCShareableContent.waiting?.resume()
        SCShareableContent.waiting = nil
        await probe.value
        precondition(cachedFilterEntries.isEmpty && lastProbeHashes.isEmpty && probeTimer === replacement)
        await captureIfChanged(generation: old, intent: 0)
        precondition(admitted == 0)
        await captureIfChanged(generation: captureGeneration, intent: 0)
        precondition(admitted == 1)
        print("PASS: stale filter results, delayed captures and timer callbacks ignored across stop and restart")
    }

    private func submit(_ id: Int) async {
        await enqueueOCR(frameID: String(id), appName: "Example", windowTitle: "Test", image: synthetic(id))
    }

    private func checkQueue() async throws {
        await submit(1)
        while !(await ScreenMemorySemanticEmbedder.shared.blocked) { try await Task.sleep(nanoseconds: 1_000_000) }
        for i in 2...8 { await submit(i) }
        restartIfPermitted()
        await submit(9)
        let store = ScreenMemoryStore.shared
        precondition(pendingOCR.count == 8 && store.recorded == ["1:1", "9:3"], "Backpressure or restart failed")
        stop()
        await ScreenMemorySemanticEmbedder.shared.release()
        while !pendingOCR.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        let expected = ["1:1", "9:3", "2:1", "3:1", "4:2", "5:2", "6:1", "7:1", "8:1"]
        precondition(store.recorded == expected, "Order, error recovery or empty frame handling changed")
        startIfPermitted()
        await submit(10)
        while !pendingOCR.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        precondition(store.recorded == expected + ["10:1"], "New drain after restart failed")
        stop()
        _ = Self.accounting()
        print("PASS: eight-frame FIFO, overflow status 3, error and empty responses, drain and reuse")
    }

    static func run() async throws {
        let scheduler = ScreenMemoryCaptureScheduler()
        scheduler.startIfPermitted()
        precondition(scheduler.probeTimer == nil && scheduler.pruneTimer == nil)
        IntelligenceServices.memory = true
        await scheduler.checkStorage()
        try await scheduler.checkGeneration()
        try await scheduler.checkQueue()
    }
}
@main struct Fixture {
    static func main() async throws { try await ScreenMemoryCaptureScheduler.run() }
}
"""


def main():
    scheduler = (SERVICES / "ScreenMemoryCaptureScheduler.swift").read_text(encoding="utf-8")

    def section(start, end):
        pos = scheduler.index(start)
        return scheduler[pos:scheduler.index(end, pos)]

    code = STUBS
    code += section("    nonisolated static let enabledDefaultsKey", "    nonisolated static let defaultBlacklist")
    code += section("    private var appSwitchObserver:", "    private init()")
    code += section("    func restartIfPermitted()", "    /// 抓低分辨率缩略图算感知哈希")
    # 验证真实的采集准入条件，抵达前台应用查询处就停止，绝不枚举窗口。
    code += section("    private func captureIfChanged(", "        guard let frontApp = NSWorkspace")
    code += "        admitted += 1\n    }\n"
    code += section("    private nonisolated static func passesStorageGate()", "    /// HEIC 编码")
    code += CHECKS
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="capture-scheduler-", dir=work) as tmp:
        root = Path(tmp)
        frames = root / "frames"
        frames.mkdir()
        (frames / "existing").write_bytes(b"fixture")
        source, executable = root / "Fixture.swift", root / "fixture"
        source.write_text(code, encoding="utf-8")
        subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-O", "-swift-version", "5",
                        "-target", f"{platform.machine()}-apple-macosx15.0", "-parse-as-library",
                        str(source), "-o", str(executable)], check=True, timeout=180)
        subprocess.run(["nice", "-n", "10", str(executable), str(frames)], check=True, timeout=30)


if __name__ == "__main__":
    main()
