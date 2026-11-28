"""Offscreen AppKit checks for folder-preview command preprocessing."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "OneBoard/FolderPreviewExtension"


def main():
    with tempfile.TemporaryDirectory(prefix="oneboard-folder-key-equivalent-") as temp:
        executable = Path(temp) / "checks"
        subprocess.run([
            "xcrun", "swiftc", "-parse-as-library",
            str(SOURCE / "FolderContents.swift"),
            str(SOURCE / "PreviewSupport.swift"),
            str(SOURCE / "PreviewViewController.swift"),
            str(ROOT / "script/tests/folder_key_equivalent.swift"),
            "-framework", "Cocoa", "-framework", "QuickLookUI",
            "-framework", "QuickLookThumbnailing", "-o", str(executable),
        ], check=True)
        subprocess.run([str(executable)], check=True, timeout=15)


if __name__ == "__main__":
    main()
