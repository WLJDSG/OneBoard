"""Exercise a real native plugin replacement and a second cold start in an isolated host."""
import json
from pathlib import Path
import subprocess as sp
import tempfile

from swift_test_host import link_host
from test_finder_plugin_menu import ROOT, TESTS, install_fixture


def main():
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="shortcut-fixture-", dir=work) as directory:
        home = Path(directory)
        install_fixture(home, "native")
        folder = home / "installed" / "dev.fixture.native"
        manifest_file = folder / "manifest.json"
        manifest = json.loads(manifest_file.read_text())
        for version, action in (("1.0.0", "read"), ("2.0.0", "readV2")):
            manifest.update(version=version, features=[
                dict(id="current", title="Current", action=action, shortcut=True, menu=True)])
            manifest_file.write_text(json.dumps(manifest))
            sp.run(["ditto", "-ck", "--norsrc", folder, home / (version + ".zip")], check=True, timeout=15)

        binary = link_host(home, TESTS / "plugin_shortcuts.swift", "ShortcutFixture", testable=True)
        sp.run(["codesign", "--force", "--sign", "-", binary.parents[2]], check=True)
        temp = Path(sp.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()).resolve()
        profile = ('(version 1)(allow default)(deny network-outbound (remote ip "*:*"))(deny file-write*)'
                   f'(allow file-write* (subpath {json.dumps(directory, ensure_ascii=False)}) (literal "/dev/null"))'
                   f'(allow file-write* (subpath "{temp}/TemporaryItems"))'
                   f'(allow file-write* (regex #"^{temp}/oneboard-plugin-stage-[A-Fa-f0-9-]+(/.*)?$"))'
                   f'(deny file-read* (subpath "{Path.home()}/Library/Application Support/OneBoard")'
                   f' (subpath "{Path.home()}/Library/Preferences") (subpath "{Path.home()}/Library/Group Containers"))'
                   '(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.securityd"))')
        for step in ("replace", "restart"):
            sp.run(["sandbox-exec", "-p", profile, binary, step], check=True, timeout=30, cwd=home,
                   env=dict(HOME=directory, TMPDIR=directory + "/", CFFIXED_USER_HOME=directory, PATH="/usr/bin:/bin"))


if __name__ == "__main__":
    main()
