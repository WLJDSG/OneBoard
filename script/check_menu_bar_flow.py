#!/usr/bin/env python3
"""Run wrapping layout regressions against production code in an isolated Swift package."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parent.parent
engine = root / "OneBoard/Modules/MenuBarOrganizer/Engine"
with tempfile.TemporaryDirectory(prefix="oneboard-flow-") as folder:
    path = Path(folder)
    (path / "Sources/Flow").mkdir(parents=True)
    (path / "Tests/FlowTests").mkdir(parents=True)
    (path / "Package.swift").write_text('''// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Flow", platforms: [.macOS(.v15)], targets: [
.target(name: "Flow"), .testTarget(name: "FlowTests", dependencies: ["Flow"])
])
''')
    (path / "Sources/Flow/Policy.swift").write_text((engine / "Thaw/MenuBar/LayoutBar/MenuBarFlowLayout.swift").read_text())
    (path / "Tests/FlowTests/PolicyTests.swift").write_text((engine / "ThawTests/MenuBar/Layout/MenuBarFlowLayoutTests.swift").read_text().replace("@testable import Thaw", "@testable import Flow"))
    result = subprocess.run(["swift", "test", "--disable-sandbox", "--package-path", str(path), "--scratch-path", str(root / ".build-work/flow-tests")], timeout=180)
    raise SystemExit(result.returncode)
