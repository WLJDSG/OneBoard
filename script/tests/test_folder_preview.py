"""Focused folder-preview core checks and extension contract checks."""
from pathlib import Path
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "OneBoard/FolderPreviewExtension"

def main():
    info = plistlib.loads((SOURCE / "Info.plist").read_bytes())
    attributes = info["NSExtension"]["NSExtensionAttributes"]
    assert {"public.folder", "public.directory", "net.daringfireball.markdown", "public.json"}.issubset(set(attributes["QLSupportedContentTypes"]))
    assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.quicklook.preview"
    entitlements = plistlib.loads((SOURCE / "OneBoardFolderPreview.entitlements").read_bytes())
    assert entitlements == {
        "com.apple.security.app-sandbox": True,
        "com.apple.security.temporary-exception.mach-lookup.local-name": ["com.apple.coredrag"],
        "com.apple.security.files.user-selected.read-only": True,
        "com.apple.security.temporary-exception.mach-lookup.global-name": ["com.apple.quicklook.ThumbnailsAgent"],
    }
    with tempfile.TemporaryDirectory(prefix="oneboard-folder-preview-") as temp:
        executable = Path(temp) / "checks"
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(SOURCE / "FolderContents.swift"), str(ROOT / "script/tests/folder_preview.swift"), "-o", str(executable)], check=True)
        subprocess.run([str(executable)], check=True, timeout=15)
        thumbnails = Path(temp) / "thumbnail-checks"
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", str(SOURCE / "FolderContents.swift"),
                        str(SOURCE / "FormattedDocumentPreview.swift"),
                        str(SOURCE / "PreviewSupport.swift"), str(ROOT / "script/tests/folder_thumbnail.swift"),
                        "-framework", "Cocoa", "-framework", "QuickLookUI", "-framework", "QuickLookThumbnailing", "-framework", "WebKit",
                        "-o", str(thumbnails)], check=True)
        subprocess.run([str(thumbnails)], check=True, timeout=15)
    print("PASS: extension content-type and sandbox contracts")

if __name__ == "__main__":
    main()
