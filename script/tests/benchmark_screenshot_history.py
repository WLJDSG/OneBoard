"""截图历史离屏首开与重开。--baseline <提交> 只测该版本，省略时测工作树。"""
import argparse
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import platform
import re
import struct
import subprocess
import tempfile
from uuid import UUID
import zlib


ROOT = Path(__file__).resolve().parents[2]
SOURCES = Path("Plugins/com.oneboard.plugin.screenshot/Sources")
SDK = Path("Plugins/_SDK/OneBoardPluginSDK.swift")


def fixtures(directory):
    """同一张合成图片写入 100 个独立记录目录，两个版本使用相同的像素和排序。"""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    width, height = 2560, 1440
    pixels = bytearray()
    for y in range(height):
        pixels.append(0)
        for x in range(0, width, 16):
            pixels.extend(bytes((x // 16, y // 6, (x // 16 + y // 6) % 256)) * 16)
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(pixels, 1)) + chunk(b"IEND", b""))
    directory.mkdir()
    now = datetime.now(timezone.utc)
    for i in range(1, 101):
        identifier = str(UUID(int=i)).upper()
        folder = directory / identifier
        folder.mkdir()
        stamp = (now - timedelta(seconds=i)).strftime("%Y-%m-%dT%H:%M:%SZ")
        meta = dict(id=identifier, createdAt=stamp, updatedAt=stamp,
                    pixelWidth=width, pixelHeight=height, displayWidth=1280, displayHeight=720,
                    isLongScreenshot=False, sourceAction="复制", layers=[], mediaType="screenshot")
        (folder / "meta.json").write_text(json.dumps(meta), encoding="utf-8")
        (folder / "rendered.png").write_bytes(png)
        (folder / "base.png").write_bytes(png)


def isolated_store(source, directory):
    original = "static let shared = ScreenshotHistoryStore()"
    init = "self.fileManager = fileManager"
    if source.count(original) != 1 or source.count(init) != 1:
        raise RuntimeError("历史存储入口已变化，拒绝运行未隔离的版本")
    path = json.dumps(str(directory.resolve()), ensure_ascii=False)
    replacement = f"""static let benchRoot = URL(fileURLWithPath: {path}, isDirectory: true)
    static let shared = ScreenshotHistoryStore(
        rootDirectory: benchRoot, maxCount: 500,
        userDefaults: UserDefaults(suiteName: UUID().uuidString)!,
        observeDistributedChanges: false
    )"""
    source = source.replace(original, replacement).replace(init, """
        precondition(rootDirectory == Self.benchRoot && maxCount == 500 && !observeDistributedChanges,
                     "History fixture must stay isolated")
        self.fileManager = fileManager""")
    if original in source or replacement not in source:
        raise RuntimeError("历史存储隔离失败")
    return source


def isolated_timeline(source):
    # 保留真实的 manager.show、NSHostingView 与节点生命周期。只在临时副本关闭激活和事件监视。
    source = source.replace("override var canBecomeKey: Bool { true }", "override var canBecomeKey: Bool { false }")
    source = source.replace("NSApp.activate(ignoringOtherApps: true)", "")
    source = source.replace("panel.makeKeyAndOrderFront(nil)", "HistoryBench.present(panel)")
    source = re.sub(r"(?ms)^        globalMouseMonitor = NSEvent\.addGlobalMonitorForEvents.*?^        \}\n", "", source)
    source = re.sub(r"(?ms)^        localKeyMonitor = NSEvent\.addLocalMonitorForEvents.*?^        \}\n", "", source)
    source = source.replace("localWheelMonitor = HorizontalWheelScrollSupport.installMonitor(for: panel)", "")
    source = re.sub(r"(?m)^        let visible = screen\?\.visibleFrame .*?$",
                    "        let visible = NSRect(x: -16000, y: -16000, width: 1440, height: 900)", source)
    if ("HistoryBench.present(panel)" not in source or "canBecomeKey: Bool { false }" not in source
            or any(key in source for key in ("addGlobalMonitor", ".activate(", ".makeKey", ".orderFront"))):
        raise RuntimeError("历史浮窗展示方式已变化，无法保证离屏运行")
    # 记录真正进入 SwiftUI 图片分支的时间，命中缓存和异步解码都走同一观测点。
    source, count = re.subn(r"Image\(nsImage: (\w+)\)", r"Image(nsImage: HistoryBench.ready(\1, id: record.id))", source)
    if count != 1:
        raise RuntimeError("请核对缩略图显示插桩位置")
    return source


PROBE = r"""
import AppKit

@main @MainActor
struct HistoryBench {
    static var start: Double = 0
    static var readyAt: [UUID: Double] = [:]
    static func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime - start) * 1000 }

    static func present(_ panel: NSPanel) {
        panel.setFrame(NSRect(x: -16000, y: -16000, width: 1408, height: 214), display: false)
        precondition(!panel.canBecomeKey && NSScreen.screens.allSatisfy { !$0.frame.intersects(panel.frame) })
        panel.orderFrontRegardless()
    }

    static func ready(_ image: NSImage, id: UUID) -> NSImage {
        precondition(image.size.width > 0 && image.size.height > 0)
        if readyAt[id] == nil { readyAt[id] = elapsed() }
        return image
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        precondition(!NSScreen.screens.isEmpty && !app.isActive, "Requires a background GUI session")
        let manager = ScreenshotHistoryTimelineWindowManager.shared
        let expected = (1...6).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }
        var warm: [Double] = []
        for iteration in 0...5 {
            autoreleasepool {
                readyAt.removeAll(keepingCapacity: true)
                start = ProcessInfo.processInfo.systemUptime
                manager.show()
                let show = elapsed()
                guard let panel = manager.panel, let view = panel.contentView else { fatalError("Missing panel") }
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let display = elapsed()
                if iteration != 0 { warm.append(display) }
                let store = ScreenshotHistoryStore.shared
                while elapsed() < 30000 && (store.records.count != 100 || !expected.allSatisfy({ readyAt[$0] != nil })) {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.005))
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                }
                let times = expected.compactMap { readyAt[$0] }
                precondition(!app.isActive && !panel.isKeyWindow, "Unexpected activation")
                precondition(store.records.count == 100 && store.records.prefix(6).map(\.id) == expected,
                             "Unexpected synthetic history")
                precondition(times.count == 6, "Missing visible thumbnails, observed \(readyAt.count)")
                print(String(format: "run=%d show_ms=%.2f display_ms=%.2f first_image_ms=%.2f first_six_ms=%.2f ready=%d",
                             iteration, show, display, readyAt.values.min()!, times.max()!, readyAt.count))
                manager.close()
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        print(String(format: "warm_display_median_ms=%.2f", warm.sorted()[warm.count / 2]))
        // 计时结束后模拟另一进程更新元数据，检查重复刷新不会覆盖较新的内容。
        let store = ScreenshotHistoryStore.shared
        var changed = store.records.last!
        let folder = ScreenshotHistoryStore.benchRoot.appendingPathComponent(changed.id.uuidString, isDirectory: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        store.reload()
        RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        changed.updatedAt = Date().addingTimeInterval(60)
        changed.sourceAction = "历史复核"
        changed.isLongScreenshot = true
        try! encoder.encode(changed).write(to: folder.appendingPathComponent("meta.json"), options: .atomic)
        for _ in 0..<8 { store.reload() }
        let deadline = Date().addingTimeInterval(5)
        while store.records.first?.id != changed.id && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let list = ScreenshotHistoryTimelineView(store: store, filter: .long, onSelectRecord: { _ in }, onClose: {})
        precondition(store.records.count == 100 && store.records.first?.id == changed.id)
        precondition(list.filteredRecords.map(\.id) == [changed.id])
        precondition(store.baseImage(for: changed) != nil && store.renderedPNGData(for: changed) != nil)
        print("PASS: update ordering, long screenshot filter and original images")
    }
}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", help="只运行指定 Git 提交")
    args = parser.parse_args()

    def git(*argv):
        return subprocess.check_output(["git", *argv], cwd=ROOT, text=True, timeout=20)

    revision = git("rev-parse", "--verify", "--end-of-options", args.baseline + "^{commit}").strip() if args.baseline else None
    if revision:
        paths = [Path(p) for p in git("ls-tree", "-r", "--name-only", revision, "--", SOURCES).splitlines()]
    else:
        paths = [p.relative_to(ROOT) for p in (ROOT / SOURCES).glob("*.swift")]
    paths = [SDK] + sorted(p for p in paths if p.suffix == ".swift" and p.parent == SOURCES)
    if not {"ScreenshotHistoryStore.swift", "ScreenshotHistoryTimelineView.swift"} <= {p.name for p in paths}:
        raise RuntimeError("缺少可隔离的截图历史实现")
    print(f"revision={revision or 'worktree'} records=100 pixels=2560x1440 viewport=1408x214", flush=True)
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work, prefix="screenshot-history-") as temp:
        directory = Path(temp)
        history = directory / "synthetic"
        fixtures(history)
        for path in paths:
            source = git("show", f"{revision}:{path}") if revision else (ROOT / path).read_text(encoding="utf-8")
            if path.name == "ScreenshotHistoryStore.swift":
                source = isolated_store(source, history)
            elif path.name == "ScreenshotHistoryTimelineView.swift":
                source = isolated_timeline(source)
            (directory / path.name).write_text(source, encoding="utf-8")
        (directory / "HistoryBench.swift").write_text(PROBE, encoding="utf-8")
        sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
        if not sdk.is_dir():
            sdk = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True, timeout=15).strip())
        binary = directory / "history-bench"
        subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-sdk", sdk, "-swift-version", "5",
                        "-parse-as-library", "-target", f"{platform.machine()}-apple-macosx15.0",
                        *sorted(directory.glob("*.swift")), "-o", binary], cwd=directory, check=True, timeout=300)
        subprocess.run([binary], cwd=directory, timeout=210, check=True)


if __name__ == "__main__":
    main()
