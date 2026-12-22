"""Offscreen AppKit checks for folder-preview command preprocessing."""
from pathlib import Path
import os
import platform
import subprocess
import tempfile

sdk = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
if sdk.exists():
    os.environ["SDKROOT"] = str(sdk)

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "OneBoard/FolderPreviewExtension"


def main():
    with tempfile.TemporaryDirectory(prefix="oneboard-folder-key-equivalent-") as temp:
        executable = Path(temp) / "checks"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library", "-target", platform.machine() + "-apple-macosx15.0",
            str(SOURCE / "FolderContents.swift"),
            str(SOURCE / "PreviewSupport.swift"),
            str(SOURCE / "PreviewViewController.swift"),
            str(SOURCE / "FormattedDocumentPreview.swift"), str(SOURCE / "ArchiveBrowser.swift"),
            str(SOURCE / "ArchiveReader.swift"), "-import-objc-header", str(SOURCE / "ArchiveReader.h"), "-larchive",
            str(ROOT / "script/tests/folder_key_equivalent.swift"),
            "-framework", "Cocoa", "-framework", "QuickLookUI",
            "-framework", "QuickLookThumbnailing", "-o", str(executable),
        ], check=True)
        subprocess.run([str(executable)], check=True, timeout=15)


if __name__ == "__main__":
    main()
