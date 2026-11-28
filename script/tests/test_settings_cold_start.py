"""使用实际 App Bundle 冷启动设置，避免 XCTest 宿主没有通知权限 Bundle 的限制。"""
import os
import platform
import pathlib
import plistlib
import shlex
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "script"))
from bundle_resources import copy_resources
configuration = os.environ.get("ONEBOARD_TEST_CONFIGURATION", "debug")
build = pathlib.Path(subprocess.check_output(
    ["swift", "build", "--package-path", str(root / "OneBoard"), "-c", configuration, "--show-bin-path"],
    text=True).strip()).resolve()
with tempfile.TemporaryDirectory(prefix="oneboard-settings-smoke-") as directory:
    app = pathlib.Path(directory) / "SettingsSmoke.app"
    contents = app / "Contents"
    binary = contents / "MacOS/SettingsSmoke"
    binary.parent.mkdir(parents=True)
    with (contents / "Info.plist").open("wb") as file:
        plistlib.dump({"CFBundleIdentifier": "com.oneboard.settings-smoke", "CFBundleName": "SettingsSmoke",
                      "CFBundleExecutable": "SettingsSmoke", "CFBundlePackageType": "APPL", "LSUIElement": True}, file)
    link_file = build / "OneBoard.product/Objects.LinkFileList"
    if link_file.exists():
        objects = shlex.split(link_file.read_text())
        objects = [path for path in objects if "/OneBoard.build/" not in path]
        modules = build / "Modules"
        crypto_module = build / "CryptoBridge.build/module.modulemap"
    else:
        # Xcode 27 默认 Swift Build 将各库合并为 Products 下的 .o，模块也位于该目录。
        intermediates = build.parent.parent / "Intermediates.noindex"
        link_file = (intermediates / "OneBoard.build" / configuration.capitalize() /
                     "OneBoard-p.build/Objects-normal" / platform.machine() / "OneBoard.LinkFileList")
        objects = shlex.split(link_file.read_text())
        objects = [path for path in objects if "/OneBoard-p.build/" not in path]
        modules = build
        crypto_module = intermediates / "GeneratedModuleMaps/CryptoBridge.modulemap"
    crypto = pathlib.Path(os.environ.get("ONEBOARD_OPENSSL_ROOT",
        str(root / (".build-work/openssl-3.6.3-" + platform.machine())))) / "lib/libcrypto.a"
    command = ["swiftc", str(root / "script/tests/settings_cold_start.swift"), "-I", str(modules),
               "-Xcc", "-fmodule-map-file=" + str(crypto_module),
               "-I", str(root / "OneBoard/.build/checkouts/GRDB.swift/Sources/CSQLite"),
               "-target", platform.machine() + "-apple-macosx15.0", "-o", str(binary), "-lsqlite3",
               "-framework", "AppKit", "-framework", "LocalAuthentication", "-framework", "Security"] + objects + [str(crypto)]
    subprocess.run(command, check=True)
    resource_app = os.environ.get("ONEBOARD_TEST_RESOURCE_APP")
    resource_products = pathlib.Path(resource_app) / "Contents/Resources" if resource_app else build
    copy_resources(resource_products, app)
    subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
    result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=20)
    print(result.stdout)
    if result.returncode:
        print(result.stderr)
        raise SystemExit(result.returncode)
    assert "PASS: cold settings" in result.stdout
