#!/usr/bin/env python3
"""Compile and run deterministic multi-scenario long-screenshot stitching regressions."""

from __future__ import annotations

import os
import platform
import subprocess
import tempfile
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parents[2]
PLUGIN_DIR = ROOT_DIR / "Plugins" / "com.oneboard.plugin.screenshot"
SDK_DIR = ROOT_DIR / "Plugins" / "_SDK"
TEST_SWIFT = Path(__file__).resolve().parent / "long_screenshot_regression.swift"


def main() -> int:
    arch = platform.machine()
    swift_sources = [
        str(SDK_DIR / "OneBoardPluginSDK.swift"),
        str(SDK_DIR / "VideoExport.swift"),
    ]
    swift_sources.extend(sorted(str(p) for p in (PLUGIN_DIR / "Sources").glob("*.swift")))
    swift_sources.append(str(TEST_SWIFT))

    sdk_path = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
    sdk_26 = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
    if sdk_26.is_dir():
        sdk_path = str(sdk_26)

    with tempfile.TemporaryDirectory(prefix="oneboard-longshot-test-") as tmp:
        tmp_path = Path(tmp)
        binary = tmp_path / "long_screenshot_regression"
        module_cache = ROOT_DIR / ".build-work" / "swift-module-cache"
        module_cache.mkdir(parents=True, exist_ok=True)

        compile_cmd = [
            "xcrun",
            "swiftc",
            "-O",
            "-sdk",
            sdk_path,
            "-parse-as-library",
            "-swift-version",
            "5",
            "-target",
            f"{arch}-apple-macosx15.0",
            "-framework",
            "AppKit",
            "-framework",
            "AVFoundation",
            "-framework",
            "CoreGraphics",
            "-framework",
            "CoreImage",
            "-framework",
            "CoreMedia",
            "-framework",
            "CoreVideo",
            "-framework",
            "Foundation",
            "-framework",
            "ImageIO",
            "-framework",
            "PDFKit",
            "-framework",
            "QuartzCore",
            "-framework",
            "ScreenCaptureKit",
            "-framework",
            "SwiftUI",
            "-framework",
            "Translation",
            "-framework",
            "UniformTypeIdentifiers",
            "-framework",
            "Vision",
            *swift_sources,
            "-o",
            str(binary),
        ]
        env = dict(os.environ)
        env["CLANG_MODULE_CACHE_PATH"] = str(module_cache)
        subprocess.run(compile_cmd, check=True, env=env)
        subprocess.run([str(binary)], check=True, env=env)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
