"""Exercise the signed dual-component catalog and legacy rollbacks in isolated roots."""
import argparse
import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
FINDER = "com.oneboard.plugin.finder-enhancements"
STAGING = "com.oneboard.plugin.file-staging"


def run(*args, **options):
    return subprocess.run(args, check=True, timeout=240, **options)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--intelligence", action="store_true", help="Use split intelligence and one previous combined package")
    parser.add_argument("--schedule", action="store_true", help="Use calendar and todo instead of Finder and staging")
    parser.add_argument("current", type=Path, help="Parent of two prebuilt signed plugin directories")
    parser.add_argument("old_first", type=Path)
    parser.add_argument("old_second", type=Path, nargs="?")
    args = parser.parse_args()
    ids = ["com.oneboard.plugin.calendar", "com.oneboard.plugin.todo"] if args.schedule else [FINDER, STAGING]
    if args.intelligence:
        ids = ["com.oneboard.plugin.local-intelligence", "com.oneboard.plugin.screen-memory"]
    elif not args.old_second:
        parser.error("old_second is required for a paired fixture")
    field = "scheduleComponents" if args.schedule else "fileComponents"
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        fixture = Path(tmp)
        signing = dict(os.environ, OB_PAIR_TEST_KEY=base64.b64encode(os.urandom(32)).decode())
        public = run("swift", "-e", """
import Foundation
import CryptoKit
let key = Data(base64Encoded: ProcessInfo.processInfo.environment["OB_PAIR_TEST_KEY"]!)!
print(try Curve25519.Signing.PrivateKey(rawRepresentation: key).publicKey.rawRepresentation.base64EncodedString())
""", env=signing, capture_output=True)
        (fixture / "test.pub").write_bytes(public.stdout)

        def catalog(source, target, *extra):
            run("python3", ROOT / "script/build_plugin_catalog.py", "--plugins-dir", source,
                "--output-dir", fixture / target, "--verified", "--private-key-env", "OB_PAIR_TEST_KEY",
                *extra, env=signing)
            return json.loads((fixture / target / "catalog.json").read_text())

        for group, sources in [("current", [args.current, args.current]),
                               ("previous", [args.old_first, args.old_second])]:
            for plugin, source in zip(ids, sources):
                if args.intelligence and group == "previous" and plugin == ids[1]:
                    continue
                directory = source / plugin
                entry = json.loads((directory / "manifest.json").read_text())["entry"]
                if Path(entry).name != entry or (directory / "build.sh").exists():
                    raise ValueError("Use packaged components, not source directories")
                bundle = directory / entry
                run("codesign", "--verify", "--deep", "--strict", bundle)
                info = run("codesign", "-dv", bundle, capture_output=True, text=True)
                if "TeamIdentifier=2P7R7KYFWG" not in info.stderr.splitlines():
                    raise ValueError("Unexpected component signer")
                run("ditto", directory, fixture / group / plugin)
        paired = catalog(fixture / "current", "dist")
        if args.intelligence:
            assert {item["id"] for item in paired["plugins"]} == set(ids)
            previous = catalog(fixture / "previous", "combined")
            assert [item["id"] for item in previous["plugins"]] == ids[:1]
            # Each generation needs its own process because macOS retains native classes.
            for first in [*ids, "combined"]:
                run("nice", "-n", "10", "swift", "test", "-j", "4", "--disable-sandbox", "--filter",
                    "FeaturePluginAndEventBusTests.testIntelligenceSplit", cwd=ROOT / "OneBoard",
                    env=dict(os.environ, ONEBOARD_INTELLIGENCE_FIXTURE=tmp, ONEBOARD_FIRST_ENTRY=first))
            return
        shared = paired[field]
        assert len(shared) == 2 and len({i["downloadURL"] for i in shared}) == 1
        assert len({i["downloadURL"] for i in paired["plugins"]}) == 2
        for plugin in ids:
            old = catalog(fixture / "previous", plugin, "--plugin", plugin,
                          "--existing-catalog", fixture / "dist/catalog.json")
            assert old[field] == [i for i in shared if i["id"] != plugin]
        run("nice", "-n", "10", "swift", "test", "-j", "4", "--disable-sandbox", "--filter",
            "FeaturePluginAndEventBusTests.testFilePackage", cwd=ROOT / "OneBoard",
            env=dict(os.environ, ONEBOARD_FILES_FIXTURE=tmp))


if __name__ == "__main__":
    main()
