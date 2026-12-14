#!/usr/bin/env python3
"""Compile and run Antigravity account switch & quota refresh regression checks in an isolated temp HOME."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parents[2]
PLUGIN_DIR = ROOT_DIR / "Plugins" / "com.oneboard.plugin.ai-hub"
SDK_DIR = ROOT_DIR / "Plugins" / "_SDK"
TEST_SWIFT = Path(__file__).resolve().parent / "antigravity_accounts_regression.swift"


def main() -> int:
    swift_sources = [
        str(SDK_DIR / "OneBoardPluginSDK.swift"),
        str(SDK_DIR / "OneBoardPluginSQLite.swift"),
    ]
    swift_sources.extend(sorted(str(p) for p in (PLUGIN_DIR / "Sources").rglob("*.swift")))
    swift_sources.append(str(TEST_SWIFT))

    sdk_path = subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip()
    sdk_26 = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
    if sdk_26.is_dir():
        sdk_path = str(sdk_26)

    with tempfile.TemporaryDirectory(prefix="oneboard-agy-test-") as tmp:
        tmp_path = Path(tmp)
        binary = tmp_path / "antigravity_accounts_regression"
        home_dir = tmp_path / "home"
        home_dir.mkdir(parents=True, exist_ok=True)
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
            "arm64-apple-macosx15.0",
            "-framework",
            "AppKit",
            "-framework",
            "Foundation",
            "-framework",
            "SwiftUI",
            "-framework",
            "Security",
            "-framework",
            "WebKit",
            "-framework",
            "AuthenticationServices",
            "-framework",
            "UniformTypeIdentifiers",
            "-lsqlite3",
            *swift_sources,
            "-o",
            str(binary),
        ]
        env = dict(os.environ)
        env["CLANG_MODULE_CACHE_PATH"] = str(module_cache)
        subprocess.run(compile_cmd, check=True, env=env)

        run_env = dict(os.environ)
        run_env["HOME"] = str(home_dir)
        subprocess.run([str(binary)], check=True, env=run_env)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
