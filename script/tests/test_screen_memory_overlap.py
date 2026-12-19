"""对照逐对 overlap 和采集去重的实际 Swift 实现，检查 20 帧窗口并报告热运行 CPU 中位数。"""
import argparse
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
SERVICES = Path("Sources/LocalIntelligence/ScreenMemory/Services")
CURRENT = ROOT / "Plugins/com.oneboard.plugin.local-intelligence" / SERVICES / "ScreenMemoryTextIndex.swift"


def declaration(path, name):
    text = path.read_text(encoding="utf-8")
    start = text.index("enum ScreenMemoryTextIndex {")
    end = text.index("\n}", start) + 2
    return text[start:end].replace("ScreenMemoryTextIndex", name) + "\n"


PROBE = r"""
func original(_ text: String, _ recent: [String]) -> Bool {
    recent.contains { Before.overlap($0, text) > 0.8 }
}

let boundaries: [(String, [String], Bool)] = [
    ("empty history", [], false),
    ("", ["", "alpha"], false),
    ("the please show", ["the please show"], false),
    ("alpha beta gamma delta epsilon", ["alpha beta gamma delta theta"], false),
    ("alpha beta gamma delta epsilon zeta", ["alpha beta gamma delta epsilon theta"], true),
    ("ALPHA alpha beta", ["alpha beta gamma delta"], true),
    ("alpha beta gamma delta", ["alpha beta"], true),
    ("文档索引 进度 75%", ["不同的画面", "文档索引 进度 75%"], true),
]
for (index, test) in boundaries.enumerated() {
    let (text, recent, expected) = test
    precondition(original(text, recent) == expected, "Invalid reference at boundary \(index)")
    precondition(After.isRedundant(text, in: recent) == expected, "Mismatch at boundary \(index)")
}

// 模拟同一列表滚动，表头和列名重复，不同页的行号及任务编号不同。
func screen(_ page: Int) -> String {
    var lines = ["任务列表 Project Board · 第 \(page) 页"]
    for row in 0..<12 {
        let n = 10000 + page * 100 + row
        lines.append("任务 \(n)    Revision \(n + 5000)    审核进度 \(row * 8)%")
    }
    return lines.joined(separator: "\n")
}

let recent = (0..<20).map(screen)
let queries = (0..<20).map { i -> String in
    if i.isMultiple(of: 2) { return screen(i + 20) }
    return i % 4 == 1 ? recent[i] : recent[i].uppercased() + "\n已同步"
}
let expected = queries.map { original($0, recent) }
for (i, text) in queries.enumerated() {
    precondition(After.isRedundant(text, in: recent) == expected[i], "Mismatch at frame \(i)")
}
precondition(expected.contains(true) && expected.contains(false), "Need both new and duplicate frames")

func cpuMilliseconds() -> Double {
    var usage = rusage()
    precondition(getrusage(RUSAGE_SELF, &usage) == 0)
    let user = usage.ru_utime, system = usage.ru_stime
    return Double(user.tv_sec + system.tv_sec) * 1000 + Double(user.tv_usec + system.tv_usec) / 1000
}

// 校验阶段已预热两套分词器。交替先后次序，计时不含构造样本、编译和启动。
func measure(_ decision: (String, [String]) -> Bool) -> Double {
    let start = cpuMilliseconds()
    let results = autoreleasepool { queries.map { decision($0, recent) } }
    let elapsed = cpuMilliseconds() - start
    precondition(results == expected)
    return elapsed
}

var before = [Double](), after = [Double]()
for round in 0..<5 {
    if round.isMultiple(of: 2) { before.append(measure(original)) }
    after.append(measure(After.isRedundant))
    if !round.isMultiple(of: 2) { before.append(measure(original)) }
}
let old = before.sorted()[2], new = after.sorted()[2]
precondition(old > 0 && new > 0)
print("frames=\(queries.count) recent=\(recent.count) matches=\(expected.filter { $0 }.count) boundaries=\(boundaries.count) rounds=5")
print(String(format: "pairwise_cpu_ms=%.3f optimized_cpu_ms=%.3f reduction_pct=%.2f", old, new, 100 * (1 - new / old)))
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, help="改动前的 ScreenMemoryTextIndex.swift 路径")
    args = parser.parse_args()
    # 新检出仓库没有本地快照时，仍用当前保留的逐对调用方式作兼容性和成本对照。
    baseline = args.baseline or CURRENT
    print(f"pairwise_source={baseline}", flush=True)
    code = "import Foundation\nimport NaturalLanguage\nimport Darwin\n"
    code += declaration(baseline, "Before") + declaration(CURRENT, "After") + PROBE
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="screen-overlap-", dir=work) as tmp:
        source = Path(tmp) / "main.swift"
        executable = Path(tmp) / "overlap"
        source.write_text(code, encoding="utf-8")
        subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-O", "-swift-version", "5",
                        str(source), "-o", str(executable)], check=True, timeout=180)
        subprocess.run(["nice", "-n", "10", str(executable)], check=True, timeout=120)


if __name__ == "__main__":
    main()
