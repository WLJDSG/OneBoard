#!/usr/bin/env python3
"""Run captured-glyph regressions against production code in an isolated Swift package."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
engine = root / "OneBoard/Modules/MenuBarOrganizer/Engine"
with tempfile.TemporaryDirectory(prefix="oneboard-glyph-") as folder:
    path = Path(folder)
    (path / "Sources/Glyph").mkdir(parents=True)
    (path / "Tests/GlyphTests").mkdir(parents=True)
    (path / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Glyph", platforms: [.macOS(.v15)], targets: [
.target(name: "Glyph"), .testTarget(name: "GlyphTests", dependencies: ["Glyph"])
])
''')
    (path / "Sources/Glyph/Policy.swift").write_text((engine / "Thaw/UI/Views/MenuBarGlyphAppearance.swift").read_text())
    (path / "Tests/GlyphTests/PolicyTests.swift").write_text((engine / "ThawTests/Utilities/AdaptiveMenuBarGlyphTests.swift").read_text().replace("@testable import Thaw", "@testable import Glyph"))
    result = subprocess.run(["swift", "test", "--disable-sandbox", "--package-path", str(path), "--scratch-path", str(root / ".build-work/glyph-tests")], timeout=180)
    raise SystemExit(result.returncode)
