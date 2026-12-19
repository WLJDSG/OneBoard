"""使用合成 Office 压缩包回归插件的解压管道、超时和幻灯片顺序。"""
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parents[2]
source = root / "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence"
support = (source / "LocalIntelligencePluginSupport.swift").read_text()
extract = (source / "ScreenMemory/Services/ScreenMemoryFileIndexer+TextExtraction.swift").read_text()
# 隔离 MLX 和数据库，编译实际的 ProcessRunner 与 Office 解析代码。
runner = support[support.index("struct ProcessRunResult:"):support.index("extension Notification.Name", support.index("struct ProcessRunResult:"))]
office = extract[extract.index("    static func extractDocx"):]
with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    slides = folder / "test.pptx"
    with ZipFile(slides, "w", compression=ZIP_DEFLATED) as archive:
        for n in (1, 10, 2, 3, 4, 5, 6, 7, 8, 9):
            padding = "<a:blank/>" * 35000 if n == 2 else ""
            archive.writestr(f"ppt/slides/slide{n}.xml",
                             f"<p:sld><a:p><a:t>幻灯片{n}</a:t></a:p>{padding}</p:sld>")
        archive.writestr("ppt/slides/slideMaster.xml", "<p:sld>忽略模板</p:sld>")
    swift = folder / "main.swift"
    swift.write_text("import Foundation\n" + runner + """
enum ScreenMemoryFileIndexer {
    static let maxDocumentTextLength = 160000
""" + office + r"""
let file = URL(fileURLWithPath: CommandLine.arguments[1])
let result = ScreenMemoryFileIndexer.extractPptx(file)
precondition(result == (1...10).map { "幻灯片\($0)" }.joined(separator: "\n"))
let timeout = ProcessRunner.run(executablePath: "/bin/sleep", arguments: ["2"], timeout: 0.05)
precondition(timeout.timedOut && !timeout.succeeded)
let pipes = ProcessRunner.run(executablePath: "/bin/sh",
    arguments: ["-c", "head -c 400000 /dev/zero; head -c 400000 /dev/zero >&2"], timeout: 2)
precondition(pipes.succeeded && pipes.stdoutData.count == 400000 && pipes.stderrData.count == 400000)
""")
    binary = folder / "office"
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", swift, "-o", binary], check=True)
    subprocess.run([binary, slides], timeout=6, check=True)
