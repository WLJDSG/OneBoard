"""Exercise archive previews using private drag pasteboards and generated ZIP fixtures."""
from pathlib import Path
import os
import platform
import subprocess
import tempfile

sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
if sdk.exists():
    os.environ["SDKROOT"] = str(sdk)
import zipfile

root = Path(__file__).resolve().parents[2]
src = root / "OneBoard/FolderPreviewExtension"
with tempfile.TemporaryDirectory(dir=root / ".build-work") as tmp:
    work = Path(tmp)
    with zipfile.ZipFile(work / "sample.zip", "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("资料/a.txt", "alpha")
        z.writestr("资料/表格(2).xlsx", "nested")
        z.writestr("资料/sub/b.txt", "nested")
        z.writestr("readme.txt", "readme")
    with zipfile.ZipFile(work / "unsafe.zip", "w") as z:
        z.writestr("../outside", "blocked")
    (work / "bad.zip").write_bytes(b"invalid")
    subprocess.run(["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-parse-as-library", "-target", platform.machine() + "-apple-macosx15.0",
                    "-import-objc-header", src / "ArchiveReader.h", "-larchive", src / "ArchiveReader.swift",
                    src / "ArchiveBrowser.swift", Path(__file__).with_name("space_archive.swift"),
                    "-o", work / "test"], check=True)
    subprocess.run([work / "test", work], check=True, timeout=20)
