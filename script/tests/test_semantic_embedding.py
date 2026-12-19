"""在独立进程运行本地语义插件，只使用已安装的模型和合成文本。先构建 Release 插件。"""
import argparse
import array
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / ".build-work/local-intelligence-swiftpm"
RELEASE = BUILD / "release"
SWIFT = r"""
import Foundation
import LocalIntelligence
import MLX

@main struct Probe {
    static func cpu() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1000
    }

    static func stamp(_ label: String, _ start: Double) {
        print("stage", label, cpu() - start, Memory.activeMemory, Memory.cacheMemory, Memory.peakMemory)
        fflush(stdout)
        _ = readLine()
    }

    static func main() async throws {
        let encoder = ScreenMemorySemanticEmbedder.shared
        let dir = ScreenMemorySemanticEmbedder.modelDirectoryURL
        for file in ["model.safetensors", "vocab.txt", "config.json"] {
            let attrs = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(file).path)
            precondition((attrs[.size] as? NSNumber)?.intValue ?? 0 > 0)
        }
        precondition(!ProcessInfo.processInfo.isLowPowerModeEnabled, "低电量模式会跳过批处理")
        let dimension = ScreenMemorySemanticEmbedder.embeddingDim
        let sample = String(repeating: "OneBoard 本地文件识别测试。背景笔记。", count: 50)
        await encoder.unload()
        var start = cpu()
        var data: [Float] = []
        func append(_ vector: [Float]?) {
            guard let vector, vector.count == dimension else { fatalError("向量缺失或维数错误") }
            let norm = vector.reduce(Float.zero) { $0 + $1 * $1 }
            precondition(abs(norm - 1) < 0.01)
            data.append(contentsOf: vector)
        }
        append(await encoder.embed(sample))
        stamp("single", start)
        start = cpu()
        append(await encoder.embed("oneboard 文件"))
        for length in [13, 31, 64, 86, 128, 165, 201, 246, 301, 352, 409, 477, 512] {
            append(await encoder.embed(String(repeating: "文", count: length - 2)))
        }
        stamp("tail", start)
        start = cpu()
        let texts = (1...8).map { "记录\($0)" + sample }
            + ["检索测试", "你好", "OneBoard 文件", String(sample.prefix(127)), String(sample.prefix(201))]
        let batch = await encoder.embedBatch(texts)
        precondition(batch.count == texts.count)
        batch.forEach(append)
        append(await encoder.embedQuery("本地文件"))
        stamp("batch", start)
        try data.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: "vectors.bin")) }
        if CommandLine.arguments.contains("--idle") {
            try await Task.sleep(nanoseconds: 33_000_000_000)
            stamp("idle", cpu())
            precondition(Memory.activeMemory < 1024 * 1024 && Memory.cacheMemory < 1024 * 1024)
        }
        await encoder.unload()
        stamp("released", cpu())
        precondition(Memory.activeMemory < 1024 * 1024 && Memory.cacheMemory < 1024 * 1024)
        let empty = await encoder.embedQuery("  ")
        precondition(empty == nil)

        // 不经推理，单独对比 WordPiece 截断点、子词回退、控制字符和过长单词。
        let samples = ["", "文件\t检索 café Ａ OneBoard/SDK 🪁", "foo.bar-baz@openai.com",
                       "HelloWorld你好", "wordpieces𠀀", String(repeating: "q", count: 101), sample]
        var pieces: [Int32] = []
        for limit in [2, 3, 8, 512] {
            let tokenizer = ScreenMemoryWordPieceTokenizer(modelDirectory: dir, maxSequenceLength: limit)!
            for text in samples {
                let tokens = tokenizer.encode(text)
                precondition((2...limit).contains(tokens.tokenIDs.count))
                precondition(tokens.attentionMask == Array(repeating: 1, count: tokens.tokenIDs.count))
                pieces.append(Int32(tokens.tokenIDs.count))
                pieces += tokens.tokenIDs
            }
        }
        try pieces.withUnsafeBytes { try Data($0).write(to: URL(fileURLWithPath: "tokens.bin")) }
    }
}
"""


def compile_probe(folder):
    source = folder / "Probe.swift"
    source.write_text(SWIFT, encoding="utf-8")
    includes = ["mlx-swift-lm/Libraries/MLXCXGrammar/include", "swift-numerics/Sources/_NumericsShims/include",
                "GRDB.swift/Sources/CSQLite", "mlx-swift/Source/Cmlx/include"]
    flags = [arg for name in includes for arg in ("-I", BUILD / "checkouts" / name)]
    modules = BUILD / "out/Intermediates.noindex/GeneratedModuleMaps"
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-parse-as-library", "-j", "4", "-O",
                    "-sdk", sdk, "-I", RELEASE, "-Xcc", f"-fmodule-map-file={modules}/yyjson.modulemap", *flags,
                    "-target", "arm64-apple-macosx15.0", "-L", RELEASE, "-lLocalIntelligence",
                    "-Xlinker", "-rpath", "-Xlinker", RELEASE, source, "-o", folder / "probe"],
                   check=True, timeout=180)
    bundle = "mlx-swift_Cmlx.bundle"
    shutil.copytree(RELEASE / bundle, folder / bundle)
    shutil.copyfile(folder / bundle / "Contents/Resources/default.metallib", folder / "mlx.metallib")


def run(folder, label, library, idle):
    env = os.environ.copy()
    env["DYLD_LIBRARY_PATH"] = str(library)
    if not (library / "libLocalIntelligence.dylib").is_file():
        raise FileNotFoundError(library)
    with subprocess.Popen([folder / "probe", *(["--idle"] if idle else [])], cwd=folder, env=env,
                          text=True, stdout=subprocess.PIPE, stdin=subprocess.PIPE) as proc:
        for line in proc.stdout:
            if not line.startswith("stage "):
                continue
            _, stage, cpu, active, cached, peak = line.split()
            summary = subprocess.check_output(["vmmap", "-summary", str(proc.pid)], text=True, timeout=15)
            footprint = re.findall(r"Physical footprint.*?:\s+(\S+)", summary)
            graphics = [row.split()[4] for row in summary.splitlines() if row.startswith("IOAccelerator (graphics)")]
            print(label, stage, f"cpu_ms={float(cpu):.2f}", f"active={active} cache={cached} mlx_peak={peak}",
                  f"footprint/peak={footprint} graphics_dirty={graphics}", flush=True)
            proc.stdin.write("\n")
            proc.stdin.flush()
        if proc.wait(timeout=15):
            raise RuntimeError(f"{label} 探针失败")
    values = array.array("f", (folder / "vectors.bin").read_bytes())
    width, rem = divmod(len(values), 29)
    assert rem == 0 and width in (384, 512, 768)
    return [values[i:i + width] for i in range(0, len(values), width)]


def cosine(a, b):
    return sum(x*y for x, y in zip(a, b)) / math.sqrt(sum(x*x for x in a) * sum(y*y for y in b))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, help="可选，同 ABI 的旧版 Release 动态库目录")
    parser.add_argument("--idle", action="store_true", help="等待并验证新版自动卸载")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=BUILD) as tmp:
        folder = Path(tmp)
        compile_probe(folder)
        before = run(folder, "baseline", args.baseline.resolve(), False) if args.baseline else None
        tokens = (folder / "tokens.bin").read_bytes() if before else None
        after = run(folder, "current", RELEASE, args.idle)
        if before:
            assert tokens == (folder / "tokens.bin").read_bytes()
            assert len(before[0]) == len(after[0])
            worst = min(cosine(a, b) for a, b in zip(before, after))
            # 对同一条查询，比较内容不同的候选，忽略近乎相同的重复长段落。
            def rank(rows):
                return sorted([0, 1, 23, 24, 25, 26, 27], key=lambda i: -cosine(rows[i], rows[-1]))
            print("exact", sum(a == b for a, b in zip(before, after)), "min_cosine", worst,
                  "rank", rank(before), rank(after))
            assert worst > 0.99999 and rank(before) == rank(after)


if __name__ == "__main__":
    main()
