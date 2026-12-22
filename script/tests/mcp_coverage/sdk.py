"""Build the SDK example in a separate, sandboxed development host. No installed client is used."""

import json
import os
import plistlib
import shutil
import subprocess as sp
from pathlib import Path

from swift_test_host import link_host

from . import fixtures as f

SAMPLE = f.PLUGINS / "_Templates/sample-native-plugin"


def sign_local(path):
    identity = os.environ.get("ONEBOARD_CODESIGN_IDENTITY")
    if not identity or identity == "-":
        raise RuntimeError("A local development team identity is required for the SDK suite")
    result = sp.run(
        ["codesign", "--force", "--sign", identity, "--timestamp=none", path], capture_output=True, timeout=45
    )
    if result.returncode:
        raise RuntimeError("Failed to sign local SDK fixture")
    f.run(["codesign", "--verify", "--strict", "--deep", path], timeout=30)


def archive(root, directory, target):
    f.run(["ditto", "-ck", "--norsrc", directory, root / target])


def sdk_host(home):
    binary = link_host(
        home,
        f.SRC / "SDK.swift",
        "CoverageSDK",
        testable=True,
        extra_sources=[*f.WIRE, "-package-name", "oneboard"],
    )
    app = binary.parents[2]
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    current = plistlib.loads((f.ROOT / "OneBoard/Resources/Info.plist").read_bytes())
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        info[key] = current[key]
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    lib = contents / "Frameworks/OneBoardAutomation.dylib"
    lib.parent.mkdir()
    shutil.copy2(f.ROOT / "CoreRust/target/release/liboneboard_ffi.dylib", lib)
    f.run(["install_name_tool", "-id", "@rpath/OneBoardAutomation.dylib", lib])
    sign_local(lib)
    assets = contents / "Resources"
    assets.mkdir(exist_ok=True)
    sample = home / "example"
    entry = sample / "TextSize.bundle/Contents"
    (entry / "MacOS").mkdir(parents=True)
    shutil.copy2(SAMPLE / "Info.plist", entry)
    shutil.copy2(SAMPLE / "manifest.json", sample)
    f.run(
        f.SWIFT
        + [
            "-emit-library",
            "-module-name",
            "ExampleTextSize",
            f.SDK / "OneBoardPluginSDK.swift",
            SAMPLE / "TextSize.swift",
            "-o",
            entry / "MacOS/TextSize",
        ]
    )
    sign_local(entry.parent)
    archive(assets, sample, "example.zip")
    metadata = plistlib.loads((entry / "Info.plist").read_bytes())
    declaration = json.loads((sample / "manifest.json").read_bytes())
    assert metadata["CFBundleIdentifier"] == declaration["id"]
    assert metadata["OneBoardAutomationActions"] == declaration["automation"]["actions"]
    assert metadata["OneBoardAutomationVersion"] == declaration["automation"]["contractVersion"]
    assert metadata["CFBundleShortVersionString"] == declaration["version"]
    metadata["CFBundleShortVersionString"] = declaration["version"] = "1.1.0"
    (sample / "manifest.json").write_text(json.dumps(declaration))
    (entry / "Info.plist").write_bytes(plistlib.dumps(metadata))
    sign_local(entry.parent)
    archive(assets, sample, "upgrade.zip")
    # Pre-automation plugin, compiled without either optional method or the SDK.
    folder = home / "legacy"
    bundle = folder / "Receiver.bundle"
    identifier = "dev.example.legacy"
    receiver = f.bundle_info(
        bundle, identifier, "ExampleLegacyEntry", {"CFBundleShortVersionString": "1.0.0"}
    )
    f.run(
        f.NICE
        + [
            "xcrun",
            "clang",
            "-bundle",
            "-fobjc-arc",
            "-DRECEIVER=ExampleLegacyEntry",
            f.SRC / "DispatchReceiver.m",
            "-framework",
            "Foundation",
            "-o",
            receiver,
        ]
    )
    sign_local(bundle)
    (folder / "manifest.json").write_text(
        json.dumps(
            dict(
                id=identifier,
                name="Legacy",
                version="1.0.0",
                pluginApiVersion=2,
                kind="nativeBundle",
                entry=bundle.name,
                permissions=[],
            )
        )
    )
    archive(assets, folder, "legacy.zip")
    sign_local(app)
    return binary


def sdk_files(home: Path):
    assets = home / "CoverageSDK.app/Contents/Resources"
    for name in ["example", "legacy"]:
        f.run(["ditto", "-xk", assets / f"{name}.zip", home / name])
    invalid = home / "damaged"
    shutil.copytree(home / "example", invalid, symlinks=True)
    description = invalid / "TextSize.bundle/Contents/Info.plist"
    metadata = plistlib.loads(description.read_bytes())
    metadata["CFBundleShortVersionString"] = "invalid"
    description.write_bytes(plistlib.dumps(metadata))
    if (
        sp.run(
            ["codesign", "--verify", "--strict", invalid / "TextSize.bundle"], capture_output=True, timeout=30
        ).returncode
        == 0
    ):
        raise RuntimeError("Invalid signature control was accepted")
    local = home / "unsigned"
    shutil.copytree(home / "example", local)
    f.sign(local / "TextSize.bundle")
