"""用合成图比较进程内 Vision 与文件索引识别进程。--benchmark 额外采集两组独立宿主的物理内存。"""
import argparse
import json
import os
import platform
import re
import select
import shlex
import signal
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PLUGIN = ROOT / "Plugins/com.oneboard.plugin.local-intelligence"
SERVICES = PLUGIN / "Sources/LocalIntelligence/ScreenMemory/Services"

# 生成器、旧实现、新实现各用一个进程。识别时只载入相同的已编码数据，避免把绘图开销算入结果。
RUNNER = r"""
import CoreGraphics
import CoreText
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

private func createImage(_ number: Int) -> Data {
    let width = number == 0 ? 1920 : 1280
    let height = 800
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let headings = ["ARCHITECTURE DIAGRAM", "OFFLINE DOCUMENT", "IMAGE INDEX TEST"]
    let captions = ["SERVER 2026", "INVOICE 057", "PROJECT 123"]
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 88, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
    ]
    for (row, string) in [headings[number], captions[number]].enumerated() {
        context.textPosition = CGPoint(x: 64, y: 630 - 136 * row)
        let line = NSAttributedString(string: string, attributes: attributes)
        CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), context)
    }
    for i in 0..<7 {
        context.setFillColor(CGColor(red: 0.1, green: CGFloat(i + 2) / 10, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 64 + i * 150, y: 70, width: 110, height: 48 + ((i + number) % 7) * 48))
    }
    let type = number == 1 ? UTType.jpeg : UTType.png
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output as CFMutableData, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    return output as Data
}

private func createLargeImage(at url: URL) throws {
    let width = 3200
    let height = 2800
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 255, count: bytesPerRow * height)
    var state: UInt32 = 0x1234_5678
    for i in stride(from: 0, to: pixels.count, by: 4) {
        state ^= state << 13
        state ^= state >> 17
        state ^= state << 5
        pixels[i] = UInt8(truncatingIfNeeded: state)
        pixels[i + 1] = UInt8(truncatingIfNeeded: state >> 8)
        pixels[i + 2] = UInt8(truncatingIfNeeded: state >> 16)
        pixels[i + 3] = 255
    }
    let context = pixels.withUnsafeMutableBytes { raw -> CGContext in
        CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    // 顶部白底横幅放置清晰大字，其余区域保持高熵噪声以确保 PNG 文件 > 24 MB。
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: height - 520, width: width, height: 520))
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 220, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
    ]
    context.textPosition = CGPoint(x: 160, y: height - 340)
    let line = NSAttributedString(string: "LARGE IMAGE 2026", attributes: attributes)
    CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), context)
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Failed to create large synthetic PNG")
    }
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination), "Failed to finalize large synthetic PNG")
}

private func syntheticFrame(_ lines: [String]) -> CGImage {
    let context = CGContext(data: nil, width: 1280, height: 400, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 1280, height: 400))
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("PingFangSC-Regular" as CFString, 88, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
    ]
    for (row, string) in lines.enumerated() {
        context.textPosition = CGPoint(x: 64, y: 260 - 150 * row)
        let line = NSAttributedString(string: string, attributes: attributes)
        CTLineDraw(CTLineCreateWithAttributedString(line as CFAttributedString), context)
    }
    return context.makeImage()!
}

private func checkFrameRequests(_ client: FileImageWorkerClient, file: Data, expectedFile: String) throws {
    guard let pid = client.runningPID else { fatalError("Missing worker before screen OCR") }
    let frame = syntheticFrame(["屏幕记忆测试", "SERVER 2026"])
    let blank = syntheticFrame([])
    let text = try client.recognizeFrame(frame)
    precondition(client.runningPID == pid, "Screen OCR replaced the file worker")
    let indexed = try client.analyze(file)
    precondition(indexed == expectedFile && client.runningPID == pid, "File indexing changed after screen OCR")
    let empty = try client.recognizeFrame(blank)
    precondition(empty.isEmpty && client.runningPID == pid, "Blank frame returned text or replaced the worker")
    let repeated = try client.recognizeFrame(frame)
    precondition(repeated == text && client.runningPID == pid, "Channel changed after an empty response")

    // 连续请求结束后再启动宿主 Vision，避免冷启动期间助手已空闲退出。
    let reference = try ScreenMemoryImageIndex.recognizeFrame(frame)
    let emptyReference = try ScreenMemoryImageIndex.recognizeFrame(blank)
    precondition(!reference.isEmpty && !reference.hasPrefix("图片"), "Expected plain OCR text without image tags")
    precondition(text == reference && empty == emptyReference, "Screen OCR differs from in-process output")
}

private func cpu() -> (host: Double, children: Double) {
    func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
    var host = rusage(), children = rusage()
    getrusage(RUSAGE_SELF, &host)
    getrusage(RUSAGE_CHILDREN, &children)
    return (ms(host.ru_utime) + ms(host.ru_stime), ms(children.ru_utime) + ms(children.ru_stime))
}

private func emit(_ message: [String: Any]) throws {
    var data = try JSONSerialization.data(withJSONObject: message)
    data.append(10)
    FileHandle.standardOutput.write(data)
}

@main
struct Fixture {
    static func main() throws {
        let args = CommandLine.arguments
        let mode = args[1]
        if mode == "stall" {
            // 保持 stdin 套接字打开但不响应，模拟图像识别挂起。
            Thread.sleep(forTimeInterval: 25)
            return
        }
        let root = URL(fileURLWithPath: args[2], isDirectory: true)
        let paths = (0..<3).map { root.appendingPathComponent("sample-\($0).data") }
        if mode == "generate" {
            for (index, path) in paths.enumerated() { try createImage(index).write(to: path) }
            return
        }
        let images = try paths.map { try Data(contentsOf: $0) }
        let executable = URL(fileURLWithPath: args[3])
        if mode == "timeout" {
            let client = FileImageWorkerClient(executable: executable, timeout: 12)
            let start = ProcessInfo.processInfo.systemUptime
            do {
                _ = try client.analyze(images[0])
                fatalError("Expected the stalled helper to time out")
            } catch FileImageChannel.Failure.timeout {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                precondition(elapsed >= 11.5 && elapsed < 20, "Missing timeout or helper slept to completion")
                precondition(client.runningPID == nil, "Timed-out connection was retained")
            }
            let output = try client.analyze(images[0])
            precondition(client.runningPID != nil && output != nil, "Client did not recover after timeout")
            try emit(["recovered": output!])
            return
        }
        let client: FileImageWorkerClient? = mode == "direct" ? nil :
            FileImageWorkerClient(executable: mode == "fallback" ? nil : executable)
        func analyze(_ data: Data) throws -> String? {
            if let client { return try client.analyze(data) }
            return try ScreenMemoryImageIndex.analyze(data)
        }
        var outputs = [String]()
        var worker: Int32 = 0
        let before = cpu()
        let start = ProcessInfo.processInfo.systemUptime
        for image in images {
            let output = try autoreleasepool { try analyze(image) }
            guard let output, output.hasPrefix("图片") else { fatalError("Missing image classification") }
            outputs.append(output)
            if mode == "worker" {
                guard let pid = client?.runningPID, pid > 0 else { fatalError("No worker after analysis") }
                precondition(worker == 0 || worker == pid, "Spawned a new worker per image")
                worker = pid
            } else {
                precondition(client?.runningPID == nil, "Unexpected worker during local analysis")
            }
        }
        let end = ProcessInfo.processInfo.systemUptime
        let active = cpu()
        precondition(outputs.contains { $0.contains("\n") }, "No text detected in synthetic images")
        try emit(["outputs": outputs, "pid": Int(worker), "wall_ms": (end - start) * 1000,
                  "host_cpu_ms": active.host - before.host])
        if mode == "worker" || args[4] == "benchmark" {
            // 活跃期快照由 Python 在上条消息后立即读取。保持主循环可调度，等待默认 4 秒空闲退出。
            while ProcessInfo.processInfo.systemUptime - end < 6 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
                Thread.sleep(forTimeInterval: 0.04)
            }
            precondition(client?.runningPID == nil, "Worker client still has a PID after six idle seconds")
            if worker != 0 {
                precondition(kill(worker, 0) == -1 && errno == ESRCH, "Idle worker is still running")
            }
            let idle = cpu()
            try emit(["child_cpu_ms": idle.children - before.children, "idle_host_cpu_ms": idle.host - active.host])
            _ = readLine() // 空闲期物理内存采样完成后，才会重新启动识别进程。
        }
        for invalid in [Data("not an image".utf8), Data()] {
            let result = try analyze(invalid)
            precondition(result == nil, "Invalid image produced an index entry")
        }
        if mode == "worker" {
            let repeated = try analyze(images[0])
            precondition(repeated == outputs[0] && client?.runningPID != nil, "Failed to restart after idle")
            // 屏幕帧单独验收，不计入三张文件图片的耗时和内存。
            guard let client else { fatalError("Missing worker client") }
            try checkFrameRequests(client, file: images[1], expectedFile: outputs[1])
            // 回归：> 24 MB 图片经流式缩略降采样后送独立进程识别，不放大 IPC 限制。
            let largeURL = root.appendingPathComponent("large-sample.png")
            try createLargeImage(at: largeURL)
            let largeSize = (try largeURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            precondition(largeSize > ScreenMemoryImageIndex.byteLimit && largeSize <= ScreenMemoryImageIndex.maxFileSizeBytes,
                         "Large fixture size out of range: \(largeSize)")
            guard let payload = ScreenMemoryImageIndex.downsampledPayload(for: largeURL) else {
                fatalError("downsampledPayload returned nil for >24MB image")
            }
            precondition(!payload.isEmpty && payload.count <= ScreenMemoryImageIndex.byteLimit,
                         "Downsampled payload exceeded IPC limit: \(payload.count)")
            guard let largeOutput = try client.analyze(payload) else {
                fatalError("Worker failed to analyze downsampled large image")
            }
            precondition(largeOutput.hasPrefix("图片") && (largeOutput.contains("LARGE") || largeOutput.contains("2026")),
                         "Unexpected large image OCR output: \(largeOutput)")
        }
    }
}
"""


def compile_swift(work, files, name):
    executable = work / name
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-O", "-swift-version", "5",
                    "-target", f"{platform.machine()}-apple-macosx15.0", "-parse-as-library",
                    *files, "-o", executable], cwd=work, check=True, timeout=180)
    return executable


def footprint(pid):
    process = subprocess.run(["vmmap", "-summary", str(pid)], capture_output=True, text=True, timeout=10)
    match = re.search(r"Physical footprint:\s*([\d.]+)\s*([KMG])", process.stdout)
    if not match:
        raise RuntimeError(f"Could not read vmmap physical footprint for fixture PID {pid}")
    return float(match[1]) * {"K": 1 / 1024, "M": 1, "G": 1024}[match[2]]


def message(process):
    if not select.select([process.stdout], [], [], 120)[0]:
        raise TimeoutError("Fixture did not reach its next checkpoint")
    line = process.stdout.readline()
    if not line:
        raise RuntimeError(f"Fixture exited before checkpoint, status {process.wait(timeout=10)}")
    return json.loads(line)


def run(runner, mode, helper, benchmark=False):
    args = [runner, mode, runner.parent, helper, "benchmark" if benchmark else "check"]
    with subprocess.Popen(args, stdout=subprocess.PIPE, stdin=subprocess.PIPE, bufsize=0,
                          start_new_session=True) as process:
        try:
            active = message(process)
            if benchmark:
                # 先采样寿命较短的子进程，两个进程均按 vmmap 的 physical footprint 统计。
                child = footprint(active["pid"]) if active["pid"] else 0
                host = footprint(process.pid)
            if benchmark or mode == "worker":
                idle = message(process)
                if benchmark:
                    idle_host = footprint(process.pid)
                    metrics = {
                        "wall_ms": active["wall_ms"], "host_cpu_ms": active["host_cpu_ms"],
                        "child_cpu_ms": idle["child_cpu_ms"],
                        "total_cpu_ms": active["host_cpu_ms"] + idle["child_cpu_ms"],
                        "idle_host_cpu_ms": idle["idle_host_cpu_ms"],
                        "active_host_MiB": host, "active_child_MiB": child,
                        "active_sum_MiB": host + child, "idle_6s_sum_MiB": idle_host,
                    }
                    print(mode, json.dumps({k: round(v, 2) for k, v in metrics.items()}), flush=True)
                process.stdin.write(b"\n")
            if process.wait(timeout=60):
                raise subprocess.CalledProcessError(process.returncode, args)
            return active
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--benchmark", action="store_true", help="对独立宿主及其识别进程运行 vmmap -summary")
    parser.add_argument("--helper", type=Path, help="使用本地已签名的识别助手做验收")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="oneboard-image-worker-") as temp:
        work = Path(temp)
        index, channel, client, entry = sources = [
            SERVICES / "ScreenMemoryImageIndex.swift", SERVICES / "FileImageChannel.swift",
            SERVICES / "FileImageWorkerClient.swift", PLUGIN / "Helpers/FileImageWorker.swift",
        ]
        for source in sources:
            (work / source.name).write_bytes(source.read_bytes())
        (work / "Fixture.swift").write_text(RUNNER)
        helper = (args.helper.resolve(strict=True) if args.helper else
                  compile_swift(work, [index.name, channel.name, entry.name], "FileImageWorker"))
        runner = compile_swift(work, [index.name, channel.name, client.name, "Fixture.swift"], "Fixture")
        subprocess.run([runner, "generate", work], check=True, timeout=20)
        baseline = run(runner, "direct", helper, args.benchmark)["outputs"]
        for mode in ("worker", "fallback"):
            result = run(runner, mode, helper, args.benchmark and mode == "worker")
            if baseline != result["outputs"]:
                raise RuntimeError(f"{mode} changed the OCR or classification output")
        print("PASS: PNG/JPEG exact output, invalid data, nil-path fallback, reuse, idle exit and restart", flush=True)
        print("PASS: exact screen OCR, blank frame and mixed file/frame requests in one worker", flush=True)
        print("PASS: >24MB PNG downsampled below IPC limit and recognized by worker", flush=True)
        stall = work / "stall-once"
        marker = shlex.quote(str(work / "first-request"))
        stall.write_text(f'#!/bin/sh\nif [ ! -e {marker} ]; then\n  : > {marker}\n  exec {shlex.quote(str(runner))} stall\nfi\n'
                         f'exec {shlex.quote(str(helper))} "$@"\n')
        stall.chmod(0o700)
        if run(runner, "timeout", stall)["recovered"] != baseline[0]:
            raise RuntimeError("Output changed after timeout recovery")
        print("PASS: timed-out helper was replaced by a working process on the next request")


if __name__ == "__main__":
    main()
