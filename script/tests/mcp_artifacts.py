"""Read-only T12 checks on the signed release and the configured official bundle set."""

import hashlib
import json
import mmap
import plistlib
import runpy
from pathlib import Path

from mcp_coverage import evidence
from test_mcp_local_access import ROOT, check_signature

# Strings shared with the isolated fixtures, never part of the public tool registry.
MARKERS = (
    b"Run one local fixture",
    b"ob_fixture_call",
    b"OneBoardPluginTestAdapter",
    b"OneBoardPluginTestHandles",
    b"ONEBOARD_SDK_TESTING",
    b"dev.fixture.receiver",
    b"example.text_size",
    b"m3-temporary-authorization-item",
    b"Recording fixture",
)


def scan(path):
    if not path.is_file() or path.is_symlink() or path.stat().st_size == 0:
        raise ValueError("Expected an installed executable")
    with (
        path.open("rb") as stream,
        mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data,
    ):
        if any(data.find(marker) >= 0 for marker in MARKERS):
            raise ValueError("Development artifact in release executable")
        return hashlib.sha256(data).hexdigest()


def release_images(app, plugins, meta):
    if app.is_symlink() or plugins.is_symlink():
        raise ValueError("Expected physical artifact roots")
    team = check_signature(app, "com.oneboard.mac")
    if team in {"TeamIdentifier=", "TeamIdentifier=not set"}:
        raise ValueError("Unsigned team")
    base = app / "Contents"
    info = plistlib.loads((base / "Info.plist").read_bytes())
    if (
        info["CFBundleVersion"] != meta["build"]
        or info["CFBundleExecutable"] != "OneBoard"
    ):
        raise ValueError("Host build mismatch")
    files = {"host": base / "MacOS/OneBoard"}
    for tag, member, suffix in (
        ("bridge", "Helpers/OneBoardMCP", "mcp"),
        ("core", "Frameworks/OneBoardAutomation.dylib", "automation"),
    ):
        binary = base / member
        if check_signature(binary, "com.oneboard.mac." + suffix) != team:
            raise ValueError("Release component signature mismatch")
        files[tag] = binary

    check = runpy.run_path(str(ROOT / "script/build_plugin_catalog.py"))[
        "check_packaged_entry"
    ]
    for slug, version in meta["inventory"]["plugins"].items():
        name = "com.oneboard.plugin." + slug
        package = plugins / name
        path = package / "manifest.json"
        if package.is_symlink() or path.is_symlink():
            raise ValueError("Unexpected plugin link")
        source = ROOT / "Plugins" / name / "manifest.json"
        manifest = json.loads(path.read_bytes(), object_pairs_hook=evidence.unique)
        if (
            manifest
            != json.loads(source.read_bytes(), object_pairs_hook=evidence.unique)
            or manifest["id"] != name
            or manifest["version"] != version
        ):
            raise ValueError("Plugin differs from approved inventory")
        check(package, manifest)
        entry = package / manifest["entry"]
        identifier = (
            "com.oneboard.plugin.local-intelligence"
            if slug == "screen-memory"
            else name
        )
        if check_signature(entry, identifier) != team:
            raise ValueError("Plugin team mismatch")
        files[slug] = entry / "Contents/MacOS" / Path(entry).stem

    for path in files.values():
        if path.resolve() != path.absolute():
            raise ValueError("Indirect executable")
    for contents in {path.parents[1] for path in files.values()}:
        for candidate in contents.rglob("*"):
            if candidate.suffix in (".xctest", ".swiftmodule") or candidate.name in {
                "PluginTestSupport.swift",
                "CoverageWire.swift",
                "RecordCheck.app",
            }:
                raise ValueError("Test files in release")
    return {
        "sha256": {name: scan(path) for name, path in files.items()},
        "markers": len(MARKERS),
    }
