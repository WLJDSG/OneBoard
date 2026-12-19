"""对比速启搜索与本地事件分发，使用合成数据，不扫描应用目录或读取个人绑定。"""
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SHORTCUTS = Path("OneBoard/Shared/Shortcuts")
BASELINE = "b5cd1370573f3af6316e371c719b1c0c73cc2a53"


def extract(text, start, end):
    first = text.index(start)
    return text[first:text.index(end, first)]


def event_route(source, name):
    # 普通事件不进入密码框分支。如果触发依赖 KeyboardShortcuts 的 localBinding，直接判失败。
    return ("enum " + name + " {\n"
            + extract(source, "    static let storageKey", "    static func name(")
            + extract(source, "    static func handleSecureInputEvent(", "    private static var handlersRegistered")
            + """
    static func localBinding(for event: NSEvent, bindings: [String: QuickLaunchBinding]) -> QuickLaunchBinding? {
        fatalError("unexpected secure input")
    }
}
""")


BENCHMARK = r"""
func sample(_ name: String, repeats: Int, block: () -> Int) -> Int {
    _ = block()
    var durations = [Double]()
    var checksum = 0
    let startCPU = clock()
    for _ in 0..<repeats {
        let start = DispatchTime.now().uptimeNanoseconds
        checksum += autoreleasepool(invoking: block)
        durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }
    let cpuMS = Double(clock() - startCPU) * 1000 / Double(CLOCKS_PER_SEC)
    durations.sort()
    let p95 = durations[Int(ceil(Double(repeats) * 0.95)) - 1]
    print(String(format: "%@ n=%d P95=%.4fms CPU=%.2fms checksum=%d",
                 name, repeats, p95, cpuMS, checksum))
    if name.hasPrefix("search-") {
        for hz in [60, 120] {
            let overBudget = durations.filter { $0 > 1000 / Double(hz) }.count
            print("\(name) over 1/\(hz)s compute budget: \(overBudget)/\(repeats)")
        }
    }
    return checksum
}

let pairs = (0..<200).map { i in ("ExampleBoardTool\(i)", "示例工具\(i)") }
let queries = ["e", "ex", "exam", "EBT", "  s l g j  ", "工具", "Tool42", "无匹配"]
func makeEntries() -> [QuickLaunchSearchEntry<Int>] {
    pairs.enumerated().map { QuickLaunchSearchEntry($0.offset, name: $0.element.0, alternate: $0.element.1) }
}
func baseline(_ q: String) -> [Int] {
    pairs.indices.filter { Before.matchesSearchQuery(pairs[$0].0, query: q)
        || Before.matchesSearchQuery(pairs[$0].1, query: q) }
}
let start = DispatchTime.now().uptimeNanoseconds
let entries = makeEntries()
print(String(format: "index-first ms=%.4f", Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
_ = sample("index-build", repeats: 20) { makeEntries().count }
for q in queries + ["", "   ", "EBTs", "示例", "42", "tool 42"] {
    precondition(baseline(q) == QuickLaunchSearchQuery(q).results(in: entries))
}
var i = 0
let oldSearch = sample("search-before", repeats: 160) {
    defer { i += 1 }
    return baseline(queries[i % queries.count]).count
}
i = 0
let newSearch = sample("search-after", repeats: 160) {
    defer { i += 1 }
    return QuickLaunchSearchQuery(queries[i % queries.count]).results(in: entries).count
}
precondition(oldSearch == newSearch)

let bindings = Dictionary(uniqueKeysWithValues: Array("ABCDEFGHIJKLMNOPQRST").map {
    (String($0), QuickLaunchBinding(kind: "app", target: "/Example/\($0).app", title: String($0)))
})
let defaults = UserDefaults(suiteName: UUID().uuidString)!
defaults.setVolatileDomain([Before.storageKey: try JSONEncoder().encode(bindings)], forName: UserDefaults.argumentDomain)
precondition(Before.load(defaults: defaults).count == bindings.count)
let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                           context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
let oldEvent = sample("100-keys-before", repeats: 100) {
    (0..<100).reduce(0) { count, _ in
        let result = Before.handleSecureInputEvent(key, bindings: Before.load(defaults: defaults)) { _ in fatalError() }
        return count + (result === key ? 1 : 0)
    }
}
let newEvent = sample("100-keys-after", repeats: 100) {
    (0..<100).reduce(0) { count, _ in
        let result = After.handleSecureInputEvent(key, bindings: After.load(defaults: defaults)) { _ in fatalError() }
        return count + (result === key ? 1 : 0)
    }
}
precondition(oldEvent == 10_000 && oldEvent == newEvent)
"""


def main():
    work = ROOT / ".build-work/perf"
    work.mkdir(parents=True, exist_ok=True)
    path = SHORTCUTS / "QuickLaunchBindings.swift"
    old = subprocess.check_output(["git", "show", f"{BASELINE}:{path}"], cwd=ROOT, text=True)
    new = (ROOT / path).read_text()
    source = ("import AppKit\n" + extract(new, "struct QuickLaunchBinding:", "private func screenshotRuntime")
              + event_route(old, "Before") + event_route(new, "After")
              + "extension Before {\n" + extract(old, "    static func pinyinInitials(", "    static func toolVisual(")
              + "}\n" + BENCHMARK)
    main_file = work / "main.swift"
    main_file.write_text(source)
    binary = work / "benchmark-quick-launch"
    subprocess.run(["nice", "-n", "10", "swiftc", "-O", "-j", "4", "-swift-version", "5",
                    main_file, ROOT / SHORTCUTS / "QuickLaunchSearch.swift", "-o", binary], check=True)
    subprocess.run([binary], check=True, timeout=120)


if __name__ == "__main__":
    main()
