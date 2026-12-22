"""T11. Drive the Chinese macOS UI of a disposable signed OneBoard. Requires an unlocked desktop."""

import argparse
import filecmp
import json
import os
import re
import shutil
import signal
import subprocess as sp
import sys
import tempfile
from pathlib import Path

import test_mcp_local_access as live

CATALOG = json.loads((live.ROOT / "script/action_catalog.json").read_text())
PREFIX = "com.oneboard.plugin."
GROUPS = ["settings", "appearance", "hover", "schedule", "tools", "workspaces", "drag", "entries"]


def engine_copies():
    return set(live.TEMP.glob("OneBoardIntelligence-*"))


def profile(policy):
    # Darwin allocates the shared image under confstr(_CS_DARWIN_USER_TEMP_DIR), ignoring
    # TMPDIR. Never unblock existing images, the real user HOME, app group or sync roots.
    escaped = re.escape(str(live.TEMP / "OneBoardIntelligence-")).replace(r"\-", "-")
    uuid = "-".join("[A-F0-9]" * count for count in (8, 4, 4, 4, 12))
    policy += f'\n(allow file-write* file-read-data (regex #"^{escaped}{uuid}(/.*)?$"))'
    for path in engine_copies():
        policy += f"\n(deny file-read* file-write* (subpath {json.dumps(str(path))}))"
    policy += """
(deny network-inbound (local ip "*:*"))
(deny mach-lookup (global-name "com.apple.usernotifications.usernotificationservice"))
"""
    return policy, {
        "calendar_show_in_menu_bar": True,
        "macStatus.showInMenuBar": True,
        "mouseScrollingEnabled": False,
        "launcher.pinchEnabled": False,
        "app_uninstaller_sentinel_enabled": False,
        "device_battery_usb_wifi_enabled": False,
        "device_battery_low_alert_enabled": False,
    }


def load_packages(home, source):
    target = home / "Library/Application Support/OneBoard/Plugins"
    team = live.check_signature(home / "OneBoard.app", "com.oneboard.mac")
    assert team not in {"TeamIdentifier=", "TeamIdentifier=not set"}
    for slug, listed in CATALOG["plugins"].items():
        identifier = PREFIX + slug
        expected = json.loads(
            (live.ROOT / "Plugins" / identifier / "manifest.json").read_bytes()
        )
        assert expected["id"] == identifier and expected["version"] == listed["version"]
        package = target / identifier
        if not package.exists():
            incoming = source / identifier
            assert incoming.is_dir() and not incoming.is_symlink()
            manifest = incoming / "manifest.json"
            entry = incoming / expected["entry"]
            assert not manifest.is_symlink() and not entry.is_symlink()
            assert entry.resolve().parent == incoming.resolve()
            package.mkdir()
            shutil.copyfile(manifest, package / "manifest.json")
            live.ditto(entry, package / entry.name)
        actual = json.loads((package / "manifest.json").read_bytes())
        assert actual == expected and actual["kind"] == "nativeBundle", slug
        bundle_id = (
            PREFIX + "local-intelligence" if slug == "screen-memory" else identifier
        )
        assert live.check_signature(package / actual["entry"], bundle_id) == team
    print("Signed plugin copies", len(CATALOG["plugins"]), flush=True)


def check_loaded_images(d, home, existing):
    pid = (d / "host-pid").read_text()
    assert pid.isdecimal()
    records = sp.check_output(
        ["lsof", "-wn", "-a", "-p", pid, "-d", "txt", "-Fn"], text=True, timeout=6
    )
    assert str(live.PLUGINS) not in records
    folder = home / "Library/Application Support/OneBoard/Plugins"
    paths = {Path(line[1:]) for line in records.splitlines() if line.startswith("n/")}
    assert home / "OneBoard.app/Contents/MacOS/OneBoard" in paths
    expected = set()
    shared = set()
    for package in folder.glob(PREFIX + "*"):
        entry = json.loads((package / "manifest.json").read_bytes())["entry"]
        executable = package / entry / "Contents/MacOS" / Path(entry).stem
        assert executable.is_file()
        if executable.name == "LocalIntelligence":
            shared.add(executable)
        else:
            expected.add(executable)
    assert len(expected) == 17 and expected <= paths, "missing official plugin image"
    loaded = [p for p in paths if p.name == "LocalIntelligence"]
    assert len(shared) == 2 and len(loaded) == 1
    image = loaded[0]
    parent = image.parents[3]
    assert parent not in existing and parent.parent == live.TEMP
    assert re.fullmatch(r"OneBoardIntelligence-[A-F0-9-]{36}", parent.name)
    assert all(filecmp.cmp(image, source, shallow=False) for source in shared)
    print("PASS 17 independent images and one shared intelligence engine", flush=True)
    return parent


def build(d):
    main = d / "main.swift"
    shutil.copyfile(live.SOURCE / "controls.swift", main)
    sp.run(
        [
            "nice",
            "-n",
            "10",
            "xcrun",
            "swiftc",
            "-j",
            "4",
            "-swift-version",
            "5",
            "-D",
            "ONEBOARD_UI_FIXTURE",
            main,
            live.SOURCE / "interaction.swift",
            live.SOURCE / "drag.swift",
            "-o",
            d / "keys",
        ],
        check=True,
        timeout=65,
    )


def drive(d, step):
    op = sp.run(
        [d / "keys", "activate", "open", "exercise=" + step],
        cwd=live.ROOT,
        text=True,
        capture_output=True,
        timeout=95,
    )
    # Never include unfiltered accessibility trees, client paths or diagnostic logs.
    for line in op.stdout.splitlines():
        if line.startswith(("PASS ", "FAIL ", "TIME ")) and len(line) < 180:
            print(line, flush=True)
    if op.returncode or f"PASS {step} complete" not in op.stdout:
        raise RuntimeError("Desktop check failed in " + step)


def run(args):
    live.WORK.mkdir(exist_ok=True)
    assert live.WORK.resolve() == live.WORK and not live.PLUGINS.is_symlink()
    if "shelf" in args.groups:
        # A second menu-bar instance auto-opens its own shelf during the drag.
        result = sp.run(["pgrep", "-x", "OneBoard"], capture_output=True, timeout=5)
        if result.returncode != 1:
            raise RuntimeError("Shelf check requires an idle desktop with no other OneBoard instance")
    baseline = live.fingerprints()
    with tempfile.TemporaryDirectory(prefix="mcp-live-", dir=live.WORK) as tmp:
        d = Path(tmp).resolve()
        home = live.prepare(d, args.app)
        load_packages(home, args.plugins)
        sample = home / "tmp/临时样本.txt"
        data = "oneboard-test-drop\n".encode()
        sample.write_bytes(data)
        build(d)
        existing = engine_copies()
        with live.host(home, ui_profile=profile) as endpoint:
            assert not (endpoint / "stdio").exists()
            for group in args.groups:
                drive(d, group)
                assert not (endpoint / "stdio").exists()
                assert not sample.is_symlink() and sample.read_bytes() == data
            engine = check_loaded_images(d, home, existing)
        assert not engine.exists(), "test image not released"
    current = live.fingerprints()
    if baseline != current:
        changed = [
            key for key in live.PROFILES if baseline.get(key) != current.get(key)
        ]
        raise RuntimeError(
            "Concurrent configuration change, left intact: " + ", ".join(changed)
        )
    print("T11 finished, no active listener or profile changes", flush=True)


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--live",
        required=True,
        action="store_true",
        help="Use only on an available desktop",
    )
    parser.add_argument("--app", type=Path, default=Path("/Applications/OneBoard.app"))
    parser.add_argument("--plugins", type=Path, default=live.PLUGINS)
    parser.add_argument("--groups", nargs="+", choices=[*GROUPS, "shelf"], default=GROUPS)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    os.umask(0o077)
    run(parser.parse_args())
