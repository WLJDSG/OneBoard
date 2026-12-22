"""Exercise the SDK's test-only adapter with a real template and isolated JS dependencies."""

import json
import sqlite3
import subprocess
import tempfile
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SAMPLE = ROOT / "Plugins/_Templates/sample-js-plugin"
SDK = ROOT / "Plugins/_SDK/Testing/PluginTestSupport.swift"


def run(binary, root, mode):
    key = str(uuid.uuid4()).upper()
    home = root / key
    home.mkdir(mode=0o700)
    guard = root / "guard"
    guard.write_bytes(b"protected")
    rules = f"""(version 1)
(allow default)
(deny network*)
(deny user-preference*)
(deny file-write*)
(deny file-read* (subpath {json.dumps(str(Path.home()), ensure_ascii=False)}))
(allow file-read-metadata (literal "{root}"))
(allow file-read* (literal "{binary}") (literal "{root}/main.js"))
(allow file-read* file-write* (subpath "{home}"))
(deny mach-lookup (global-name "com.apple.securityd") (global-name "com.apple.cloudd")
    (global-name "com.apple.CalendarAgent") (global-name "com.apple.pboard"))
"""
    process = subprocess.run(
        ["/usr/bin/sandbox-exec", "-p", rules, binary, home, key, mode],
        cwd=root,
        env={
            "HOME": str(home),
            "CFFIXED_USER_HOME": str(home),
            "PATH": "/usr/bin:/bin",
            "TMPDIR": str(home) + "/",
        },
        timeout=15,
        capture_output=True,
        text=True,
    )
    expected = 71 if mode == "interrupt" else 0
    if process.returncode != expected:
        raise RuntimeError(
            f"{mode} returned {process.returncode}: {process.stderr[:320]}"
        )
    assert guard.read_bytes() == b"protected"
    assert (home / "fixture.sqlite").is_file()
    with sqlite3.connect(home / "fixture.sqlite") as db:
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        assert db.execute("SELECT count(*) FROM test").fetchone() == (0,)
    assert (home / "fixture.json").is_file()


def main():
    if not __debug__:
        raise RuntimeError("run with assertions enabled")
    manifest = json.loads((SAMPLE / "manifest.json").read_text())
    assert (
        "automation" not in manifest
        and manifest["commands"][0]["id"] == "formatClipboard"
    )
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="mcp-sdk-", dir=work) as directory:
        root = Path(directory)
        binary = root / "sample"
        (root / "main.js").write_bytes((SAMPLE / "main.js").read_bytes())
        subprocess.run(
            [
                "nice",
                "-n",
                "10",
                "swiftc",
                "-j",
                "4",
                "-parse-as-library",
                "-D",
                "ONEBOARD_SDK_TESTING",
                SDK,
                Path(__file__).with_name("mcp_sdk_sample.swift"),
                "-o",
                binary,
            ],
            check=True,
            timeout=90,
        )
        run(binary, root, "interrupt")
        run(binary, root, "normal")
    print(
        "SDK fixture passed: JS command, fake clipboard, permission denial, stop, private files, interrupted transaction"
    )


if __name__ == "__main__":
    main()
