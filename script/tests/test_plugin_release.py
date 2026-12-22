"""Rehearse initial and incremental official releases offline using prebuilt signed bundles."""
import argparse
import base64
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PREFIX = "com.oneboard.plugin."
# Launch only the dry-run branch. The function supplies a local previous release or a download failure.
DRIVER = r'''
gh() {
    [[ "$1 $2" == "release download" && "$7" == "--output" && -f previous.json ]] || return 1
    cp previous.json "$8"
}
source script/release_plugins.sh --dry-run --version 0.0.0 "$@"
'''


def rehearse(work, source):
    scripts = work / "script"
    scripts.mkdir()
    for name in ("build_environment.sh", "release_plugins.sh", "build_plugin_catalog.py"):
        shutil.copy2(ROOT / "script" / name, scripts)
    target = work / "Plugins"
    ids = {p.parent.name for p in (ROOT / "Plugins").glob("com.oneboard.plugin.*/manifest.json")}
    for plugin in sorted(ids):
        folder = source / plugin
        manifest = json.loads((folder / "manifest.json").read_text())
        entry = manifest["entry"]
        if manifest["id"] != plugin or Path(entry).name != entry or not entry.endswith(".bundle"):
            raise ValueError(plugin)
        bundle = folder / entry
        subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True, timeout=60)
        signer = subprocess.run(["codesign", "-dv", bundle], capture_output=True, text=True, check=True, timeout=10)
        if "TeamIdentifier=2P7R7KYFWG" not in signer.stderr.splitlines():
            raise ValueError(plugin)
        (target / plugin).mkdir(parents=True)
        shutil.copy2(folder / "manifest.json", target / plugin)
        subprocess.run(["ditto", bundle, target / plugin / entry], check=True, timeout=60)

    env = dict(os.environ, PLUGIN_SIGNING_PRIVATE_KEY=base64.b64encode(os.urandom(32)).decode(),
               ONEBOARD_CODESIGN_IDENTITY="prebuilt")
    dist = work / ".build-work/plugins-release/dist"
    previous = work / "previous.json"

    verify = """
import Foundation
import CryptoKit
let raw = Data(base64Encoded: ProcessInfo.processInfo.environment["PLUGIN_SIGNING_PRIVATE_KEY"]!)!
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw).publicKey
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let files = try JSONDecoder().decode([String: String].self, from: FileHandle.standardInput.readDataToEndOfFile())
for (name, signature) in files {
    let archive = try Data(contentsOf: folder.appendingPathComponent(name), options: .mappedIfSafe)
    guard key.isValidSignature(Data(base64Encoded: signature)!, for: archive) else { exit(1) }
}
"""

    def release(*options, failure=None):
        result = subprocess.run(["/bin/bash", "-c", DRIVER, "script/release_plugins.sh", *options],
                                env=env, cwd=work, capture_output=True, text=True, timeout=420)
        path = dist / "catalog.json"
        if failure:
            assert result.returncode and failure in result.stderr and not path.exists(), result.stderr
            return
        if result.returncode:
            raise RuntimeError(result.stderr)
        catalog = json.loads(path.read_text())
        assert {p["id"] for p in catalog["plugins"]} == ids
        signatures = {}
        for field in ("plugins", "fileComponents", "scheduleComponents"):
            for item in catalog[field]:
                archive = dist / item["downloadURL"].split("/")[-1]
                if archive.exists():
                    assert hashlib.sha256(archive.read_bytes()).hexdigest() == item["sha256"]
                    assert signatures.setdefault(archive.name, item["signature"]) == item["signature"]
        assert set(signatures) == {f.name for f in dist.glob("*.obplugin.zip")}
        subprocess.run(["swift", "-e", verify, str(dist)], env=env, input=json.dumps(signatures),
                       text=True, check=True, timeout=90)
        return catalog

    launcher = PREFIX + "launcher"
    release("--plugin", launcher, failure="Release stopped")
    previous.write_text("{}")
    release("--plugin", launcher, failure="Invalid previous plugin catalog")
    previous.write_text(json.dumps({"plugins": [{"id": launcher}] * 2}))
    release("--plugin", launcher, failure="duplicate previous plugin ID")
    previous.write_text(json.dumps({"plugins": [{"id": launcher}], "revoked": "invalid"}))
    release("--plugin", launcher, failure="Invalid previous revocations")
    original = release("--initial-catalog", "--revoked", "fixture.blocked")
    assert len(original["fileComponents"]) == len(original["scheduleComponents"]) == 2
    assert len(list(dist.glob("*.obplugin.zip"))) == len(ids) + 2
    previous.write_text(json.dumps(original))
    test_manifest = target / launcher / "manifest.json"
    saved = test_manifest.read_bytes()
    try:
        test_manifest.write_text(json.dumps({**json.loads(saved), "version": "0.0.0"}))
        release("--plugin", launcher, failure="Plugin bundle metadata mismatch")
    finally:
        test_manifest.write_bytes(saved)
    updated = release("--plugin", launcher)
    assert updated["revoked"] == ["fixture.blocked"]
    for field in ("fileComponents", "scheduleComponents"):
        assert updated[field] == original[field]
    assert len(list(dist.glob("*.obplugin.zip"))) == 1
    for item in updated["plugins"]:
        if item["id"] == launcher:
            assert item["minHostVersion"] == json.loads((target / launcher / "manifest.json").read_text())["minHostVersion"]
        else:
            assert item in original["plugins"]
    print(f"Offline release passed for {len(ids)} plugins, two groups, one update and five failure paths")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Parent of all signed official plugin directories")
    args = parser.parse_args()
    (ROOT / ".build-work").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / ".build-work") as directory:
        rehearse(Path(directory), args.source.resolve())
