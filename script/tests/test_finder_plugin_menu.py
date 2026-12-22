"""Check an AppKit menu with local native and JS fixtures. Run after the debug tests."""
import json
import os
from pathlib import Path
import plistlib
import subprocess as sp
import tempfile

from swift_test_host import link_host

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parents[1]
NICE = ["nice", "-n", "10"]


def install_fixture(home, kind):
    name = "dev.fixture." + kind
    folder = home / "installed" / name
    folder.mkdir(parents=True)
    js = kind == "javascript"
    manifest = dict(id=name, name=name, version="1.0.0", pluginApiVersion=2,
                    kind="js" if js else "nativeBundle", entry="main.js" if js else "Receiver.bundle",
                    permissions=["filesystem.selected", "launcher.commands"] if js else ["filesystem.selected"])
    target = {"command": "receive"} if js else {"action": "receive"}
    manifest["features"] = [dict(id=f"f{i}", title=f"双选计数 {i:02}", finderSelection=True, **target)
                            for i in range(60)]
    if js:
        manifest["commands"] = [dict(id="receive", title="receive"), dict(id="read", title="read")]
        (folder / "main.js").write_text("""
            var paths = [];
            oneboard.registerCommand("receive", "Receive", input => {paths = JSON.parse(input).paths; return "ok"});
            oneboard.registerCommand("read", "Read", () => JSON.stringify(paths));
        """)
    else:
        bundle = folder / "Receiver.bundle"
        mac = bundle / "Contents/MacOS"
        mac.mkdir(parents=True)
        info = dict(CFBundleIdentifier=name, CFBundleVersion="1", CFBundleExecutable="Receiver",
                    CFBundlePackageType="BNDL", NSPrincipalClass="FixtureReceiver")
        (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        sp.run(NICE + ["xcrun", "--sdk", "macosx", "clang", "-bundle", "-fobjc-arc",
                       TESTS / "finder_selection_receiver.m", "-framework", "Foundation", "-o", mac / "Receiver"],
               check=True, timeout=60)
        sp.run(["codesign", "--force", "-s", "-", bundle], check=True)
    (folder / "manifest.json").write_text(json.dumps(manifest))


def main():
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="finder-fixture-", dir=work) as directory:
        home = Path(directory)
        for kind in ("javascript", "native"):
            install_fixture(home, kind)
        binary = link_host(home, TESTS / "finder_plugin_menu.swift", "FinderPluginFixture", testable=True)
        sp.run(["codesign", "--force", "--sign", "-", binary.parents[2]], check=True)
        profile = ('(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny file-write*)'
                   f'(allow file-write* (subpath {json.dumps(directory, ensure_ascii=False)}) (literal "/dev/null"))'
                   '(deny mach-lookup (global-name "com.apple.cfprefsd.agent"))')
        sp.run(["sandbox-exec", "-p", profile, binary], check=True, timeout=18, cwd=home,
               env=dict(HOME=directory, TMPDIR=directory + "/", CFFIXED_USER_HOME=directory, PATH="/usr/bin:/bin"))


if __name__ == "__main__":
    main()
