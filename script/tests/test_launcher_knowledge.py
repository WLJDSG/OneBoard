"""运行独立插件的纯内存交互与问答片段回归。"""
from pathlib import Path
import platform
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
plugins = root / "Plugins"
sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
with tempfile.TemporaryDirectory() as directory:
    binary = Path(directory) / "regression"
    subprocess.run([
        "nice", "-n", "10", "xcrun", "swiftc", "-target", f"{platform.machine()}-apple-macosx15.0",
        *(["-sdk", sdk] if sdk.exists() else []), "-j", "4", "-swift-version", "5", "-parse-as-library",
        plugins / "_SDK/OneBoardPluginSDK.swift", plugins / "_SDK/OneBoardPluginSQLite.swift",
        *sorted((plugins / "com.oneboard.plugin.launcher/Sources").glob("*.swift")),
        plugins / "com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryTextIndex.swift",
        plugins / "com.oneboard.plugin.local-intelligence/Sources/LocalIntelligence/ScreenMemory/Services/ScreenMemoryImageIndex.swift",
        Path(__file__).with_name("launcher_knowledge_regression.swift"), "-lsqlite3", "-o", binary,
    ], check=True)
    subprocess.run([binary], check=True)
