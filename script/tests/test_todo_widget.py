"""Exercise the todo database, plugin publisher, host callback and widget reader in a private group."""
import json
import os
from pathlib import Path
import platform
import subprocess as sp
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work, prefix="todo-widget-") as directory:
        tmp = Path(directory)
        group = "dev.fixture." + tmp.name
        sdk = ROOT / "Plugins/_SDK"
        todo = ROOT / "Plugins/com.oneboard.plugin.todo/Sources"
        # Substitute the system container lookup in temporary copies. Keep both storage implementations intact.
        sources = []
        for path in (sdk / "OneBoardPluginSDK.swift", ROOT / "OneBoard/Shared/Widgets/WidgetSharedSnapshot.swift"):
            source = path.read_text()
            original = '"2P7R7KYFWG.com.oneboard.mac.widgets"'
            assert source.count(original) == 1
            copy = tmp / path.name
            identifier = "suiteName" if path.parent == sdk else "appGroupID"
            lookup = f"FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: {identifier})"
            assert source.count(lookup) == 1
            private_url = f"Optional(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent({identifier}))"
            copy.write_text(source.replace(original, json.dumps(group)).replace(lookup, private_url))
            sources.append(copy)
        binary = tmp / "WidgetCheck"
        sp.run(["nice", "-n", "10", "xcrun", "--sdk", "macosx", "swiftc", "-swift-version", "5",
                "-j", "4", "-parse-as-library", "-target", platform.machine() + "-apple-macosx15.0",
                *sources, sdk / "OneBoardPluginSQLite.swift", *sorted(todo.glob("*.swift")),
                Path(__file__).with_name("todo_widget.swift"), "-lsqlite3", "-o", binary],
               check=True, timeout=180)
        scratch = Path(sp.check_output(['getconf', 'DARWIN_USER_TEMP_DIR'], text=True).strip()).resolve() / 'TemporaryItems'
        profile = ('(version 1)(allow default)(deny network*)(deny file-write*)'
                   f'(allow file-write* (subpath {json.dumps(directory, ensure_ascii=False)}) (literal "/dev/null"))'
                   f'(allow file-write* (subpath {json.dumps(str(scratch), ensure_ascii=False)}))'
                   '(deny mach-lookup (global-name "com.apple.cfprefsd.agent"))')
        sp.run(["sandbox-exec", "-p", profile, binary], check=True, timeout=15, cwd=tmp,
               env=dict(HOME=directory, TMPDIR=directory + "/", CFFIXED_USER_HOME=directory, PATH="/usr/bin:/bin"))


if __name__ == "__main__":
    main()
