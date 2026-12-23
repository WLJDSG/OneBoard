"""用合成快照验证回想状态行和插件的实际格式化路径，不访问记忆数据库。"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
plugin = root / "Plugins/com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence"
memory = plugin / "ScreenMemory"


def declaration(path, start, indent=""):
    source = path.read_text(encoding="utf-8")
    begin = source.index(start)
    return source[begin:source.index("\n" + indent + "}", begin) + len(indent) + 2]


progress = declaration(memory / "Services/ScreenMemoryStore.swift", "struct ScreenMemoryIndexProgress {", "    ")
status = declaration(memory / "Views/ScreenMemoryWindowComponents.swift", "private var statusText: String {", "    ")
formatter = declaration(plugin / "LocalIntelligencePluginSupport.swift", "enum L10n {")
english = (root / "OneBoard/Core/Localization/English.swift").read_text(encoding="utf-8")
probe = f"""
import Foundation
{english.replace('public extension L10n', 'extension L10n')}
{formatter}
enum PluginHostBridge {{
    static var english = false
    static func localize(_ key: String) -> String {{ english ? L10n.english[key] ?? key : key }}
}}
{progress}
struct Status {{
    var progress = ScreenMemoryIndexProgress()
    var hitCount: Int?
    var isScanningFiles = false
    struct Scheduler {{ var isRunningBatch = false }}
    var idleScheduler = Scheduler()
    {status}
    func check(_ expected: String) {{
        precondition(statusText == expected, "Expected \\(expected), got \\(statusText)")
    }}
}}
var row = Status()
row.check("暂无记忆")
row.progress = ScreenMemoryIndexProgress(totalFrames: 100, indexedFileCount: 4534, factCount: 18,
                                         vectorDone: 7, vectorPending: 93)
row.check("18 条知识 · 4534 份文件 · 已入库向量索引 7%")
row.idleScheduler.isRunningBatch = true
row.check("18 条知识 · 4534 份文件 · 已入库向量索引 7%")
row.idleScheduler.isRunningBatch = false
PluginHostBridge.english = true
row.check("18 facts · 4534 files · Indexing vectors 7%")
PluginHostBridge.english = false
row.isScanningFiles = true
row.check("18 条知识 · 4534 份文件 · 扫描文件中 · 已入库向量 7%")
PluginHostBridge.english = true
row.check("18 facts · 4534 files · Scanning files · Vectors 7%")
PluginHostBridge.english = false
row.hitCount = 3
row.check("命中 3 条 · 18 条知识 · 4534 份文件")
row.hitCount = nil
row.progress.vectorPending = 0
row.check("18 条知识 · 4534 份文件 · 扫描文件中…")
PluginHostBridge.english = true
row.check("18 facts · 4534 files · Scanning files…")
PluginHostBridge.english = false
row.isScanningFiles = false
row.progress.totalFrames = 1000
row.progress.vectorDone = 999
row.progress.vectorPending = 1
row.check("18 条知识 · 4534 份文件 · 已入库向量索引 99%")
row.progress.vectorDone = 1000
row.progress.vectorPending = 0
row.check("18 条知识 · 4534 份文件")
PluginHostBridge.english = true
row.check("18 facts · 4534 files")
"""

with tempfile.TemporaryDirectory() as directory:
    source = Path(directory) / "main.swift"
    source.write_text(probe, encoding="utf-8")
    subprocess.run(["nice", "-n", "10", "xcrun", "swift", "-j", "4", source], check=True)
