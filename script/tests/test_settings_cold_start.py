"""使用实际 App Bundle 冷启动设置，避免 XCTest 宿主没有通知权限 Bundle 的限制。"""
import os
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "script"))
from bundle_resources import copy_resources
from swift_test_host import link_host, products

configuration = os.environ.get("ONEBOARD_TEST_CONFIGURATION", "debug")
with tempfile.TemporaryDirectory(prefix="oneboard-settings-smoke-") as directory:
    binary = link_host(pathlib.Path(directory), root / "script/tests/settings_cold_start.swift",
                       "SettingsSmoke", configuration=configuration)
    app = binary.parents[2]
    resource_app = os.environ.get("ONEBOARD_TEST_RESOURCE_APP")
    resource_products = pathlib.Path(resource_app) / "Contents/Resources" if resource_app else products(configuration)
    copy_resources(resource_products, app)
    subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True)
    result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=20)
    print(result.stdout)
    if result.returncode:
        print(result.stderr)
        raise SystemExit(result.returncode)
    assert "PASS: cold settings" in result.stdout
