"""Run only on a Mac with Accessibility, an available signing identity and a Chinese test UI.

Builds an independent signed client. Client processes launch the actual helper from an
isolated copy of the signed app. The source app and real client configuration stay read-only.
"""

import argparse
import hashlib
import json
import os
import plistlib
import shutil
import signal
import socket
import sqlite3
import subprocess as sp
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

TESTS = Path(__file__).resolve().parent
ROOT = TESTS.parents[1]
WORK = ROOT / ".build-work"
SOURCE = TESTS / "mcp_clients"
PLUGINS = Path.home() / "Library/Application Support/OneBoard/Plugins"
TEMP = Path(
    sp.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
).resolve()
APPS = {
    "codex": "ChatGPT",
    "workbuddy": "WorkBuddy",
    "antigravity": "Antigravity",
    "deepseek": "DeepSeek Harness",
}
PROFILES = {
    "codex": ".codex/config.toml",
    "workbuddy": ".workbuddy/mcp.json",
    "antigravity": ".gemini/config/mcp_config.json",
    "deepseek": ".dsh/profiles/desktop/cordis.patch.yml",
}
SETTINGS = {
    "screenMemory.enabled": False,
    "screenMemory.inputIntentEnabled": False,
    "screenMemoryFileIndexEnabled": False,
    "screenMemoryClipboardMemoryEnabled": False,
    "idleIntelligence.enabled": False,
    "finder_custom_menu_enabled": False,
    "oneboard.plugins.default_starter_seeded_v1": True,
    "ApplePersistenceIgnoreState": True,
    "lanDrop.enabled": False,
    "calendar_sync_with_apple_calendar": False,
    "todo_sync_with_apple_reminders": False,
    "todo_show_notifications": False,
    "calendar_show_in_menu_bar": False,
    "gateway.enabled": False,
}


def ditto(source, target):
    assert not target.exists() and not target.is_symlink()
    sp.run(["ditto", source, target], check=True, timeout=90)


def fingerprints():
    result = {}
    for name, path in PROFILES.items():
        file = Path.home() / path
        if (
            file.is_file()
            and not file.is_symlink()
            and file.stat().st_size <= 1024 * 1024
        ):
            result[name] = (
                file.stat().st_mode,
                hashlib.sha256(file.read_bytes()).digest(),
            )
    return result


def check_signature(path, identifier):
    sp.run(["codesign", "--verify", "--deep", "--strict", path], check=True, timeout=45)
    meta = sp.check_output(
        ["codesign", "-dv", path], stderr=sp.STDOUT, text=True, timeout=10
    )
    assert ("Identifier=" + identifier) in meta.splitlines()
    return next(row for row in meta.splitlines() if row.startswith("TeamIdentifier="))


def prepare(d, source):
    home = d / "home-test"
    home.mkdir(mode=0o700)
    for file in SOURCE.glob("*.py"):
        shutil.copyfile(file, d / file.name)
    for path in [
        "Library/Preferences",
        "Library/Application Support/OneBoard/Plugins",
        ".codex",
        ".workbuddy",
        ".gemini/config",
        ".dsh/profiles/desktop",
        "tmp",
    ]:
        (home / path).mkdir(parents=True, mode=0o700, exist_ok=True)
    # Reproduce relocated client homes without copying any real account or service.
    relocated = home / "profiles"
    relocated.mkdir(mode=0o700)
    for name in [".workbuddy", ".gemini", ".dsh"]:
        physical = relocated / name[1:]
        (home / name).rename(physical)
        (home / name).symlink_to(physical, target_is_directory=True)
    app = home / "OneBoard.app"
    ditto(source, app)
    team = check_signature(app, "com.oneboard.mac")
    assert team not in {"TeamIdentifier=", "TeamIdentifier=not set"}
    assert team == check_signature(
        app / "Contents/Helpers/OneBoardMCP", "com.oneboard.mac.mcp"
    )
    for name, bundle in (("text-tools", "TextTools"), ("todo", "Todo")):
        plugin = "com.oneboard.plugin." + name
        target = home / "Library/Application Support/OneBoard/Plugins" / plugin
        target.mkdir()
        path = PLUGINS / plugin
        manifest = path / "manifest.json"
        assert not path.is_symlink() and not manifest.is_symlink()
        shutil.copyfile(manifest, target / "manifest.json")
        artifact = bundle + ".bundle"
        assert not (path / artifact).is_symlink()
        ditto(path / artifact, target / artifact)
        assert check_signature(target / artifact, plugin) == team
    for key, value in [("host-home", home), ("host-path", app)]:
        (d / key).write_text(str(value))
    sp.run([sys.executable, d / "fixtures.py"], cwd=ROOT, check=True, timeout=10)
    return home


def build_driver(d, signed):
    base = ["nice", "-n", "10", "xcrun", "swiftc", "-j", "4", "-swift-version", "5"]
    sp.run([*base, SOURCE / "controls.swift", "-o", d / "keys"], check=True, timeout=75)
    if not signed:
        return
    identity = os.environ.get("ONEBOARD_CODESIGN_IDENTITY")
    if not identity or identity == "-":
        raise ValueError(
            "Set ONEBOARD_CODESIGN_IDENTITY for the independent signed client"
        )
    # SecCode must read the signed client's image to verify its identity. Keep both
    # temporary executables inside the same private HOME as the signed test app.
    executable = d / "home-test" / "mcp-signed"
    sp.run(
        [*base, TESTS / "mcp_signed_client.swift", "-o", executable],
        check=True,
        timeout=75,
    )
    peer = executable.with_name("mcp-signed-peer")
    shutil.copyfile(executable, peer)
    peer.chmod(0o700)
    for client in (executable, peer):
        sign_client(client, identity)


def sign_client(executable, identity):
    result = sp.run(
        [
            "codesign",
            "--force",
            "--sign",
            identity,
            "--identifier",
            "dev.oneboard.validation." + executable.name,
            "--options",
            "runtime",
            "--timestamp=none",
            executable,
        ],
        capture_output=True,
        timeout=35,
    )
    if result.returncode:
        raise ValueError("Could not sign independent client")


def host_policy(home, endpoint):
    forbidden = [
        "Library/Application Support/OneBoard",
        "Library/Application Support/com.oneboard.mac.ToolAccess",
        "Library/Group Containers",
        "Library/Mobile Documents",
        "Library/Preferences",
        "Library/Keychains",
        "Library/CloudStorage",
        ".codex",
        ".workbuddy",
        ".gemini",
        ".dsh",
        ".ssh",
    ]
    protected = {
        target
        for path in forbidden
        for target in (Path.home() / path, (Path.home() / path).resolve())
    }
    denied = " ".join(
        f"(subpath {json.dumps(str(target), ensure_ascii=False)})"
        for target in sorted(protected)
    )
    return f"""(version 1)
(allow default)
(deny network-outbound (remote ip "*:*"))
(deny signal (target others))
(deny file-write*)
(allow file-write* (subpath "{home}") (literal "/dev/null") (subpath "{endpoint}") (subpath "{TEMP}/TemporaryItems"))
(deny file-read-data (require-all (vnode-type REGULAR-FILE)
    (require-any (subpath "{Path.home()}") (subpath "{home.parent}"))))
(allow file-read-data (subpath "{home}"))
(deny file-read* {denied})
(deny mach-lookup (global-name "com.apple.securityd") (global-name "com.apple.cfprefsd.agent")
 (global-name "com.apple.cfprefsd.daemon") (global-name "com.apple.cloudd")
 (global-name "com.apple.CalendarAgent") (global-name "com.apple.pboard"))
(deny user-preference-write)
(deny user-preference-read (preference-domain "com.oneboard.mac"))"""


def assert_isolated(home, policy, env):
    """Test only a throwaway sibling and a private loopback sink, never real sync or user files."""
    guard = home.parent / "protected-fixture.json"
    guard.write_bytes(b'{"scope":"outside"}')
    probe = """
import os, plistlib, socket, sys
info = os.path.join(os.environ["HOME"], "OneBoard.app", "Contents", "Info.plist")
with open(info, "rb") as f:
    if plistlib.load(f)["CFBundleIdentifier"] != "com.oneboard.mac":
        raise RuntimeError("fixture app identity unavailable")
for mode in (os.O_RDONLY, os.O_WRONLY):
    try:
        fd = os.open(sys.argv[1], mode)
    except PermissionError:
        pass
    else:
        os.close(fd)
        raise RuntimeError("fixture accessible outside HOME")
with open(os.path.join(os.environ["HOME"], "tmp", "allowed"), "wb") as f:
    f.write(b"ok")
with open(os.path.join(os.environ["HOME"], "tmp", "allowed"), "rb") as f:
    if f.read() != b"ok":
        raise RuntimeError("fixture data inaccessible")
try:
    with socket.create_connection(("127.0.0.1", int(sys.argv[2])), timeout=1):
        raise RuntimeError("simulated sync endpoint reachable")
except PermissionError:
    pass
"""
    with socket.socket() as sink:
        sink.bind(("127.0.0.1", 0))
        sink.listen(1)
        result = sp.run(
            [
                "sandbox-exec",
                "-p",
                policy,
                "/usr/bin/python3",
                "-I",
                "-S",
                "-B",
                "-",
                guard,
                str(sink.getsockname()[1]),
            ],
            cwd=home,
            env=env,
            capture_output=True,
            text=True,
            input=probe,
            timeout=10,
        )
        if result.returncode:
            raise RuntimeError(
                "Host isolation preflight failed: " + result.stderr[-240:]
            )
        assert guard.read_bytes() == b'{"scope":"outside"}'
        assert (home / "tmp" / "allowed").read_bytes() == b"ok"
    print(
        "Sandbox preflight passed: outside files and simulated sync denied", flush=True
    )


def ax(d, *args):
    operation = sp.run(
        [d / "keys", *args], cwd=ROOT, capture_output=True, text=True, timeout=15
    )
    if operation.returncode:
        reason = next(
            (s for s in operation.stderr.splitlines() if s.startswith("driver: ")),
            f"driver exit {operation.returncode}",
        )
        raise ValueError(f"Isolated control {args[-1]} failed ({reason})")
    return operation.stdout


@contextmanager
def host(home, previous=False, *, ui_profile=None, enabled=False):
    d = home.parent
    app = home / "OneBoard.app"
    st = app.stat()
    endpoint = TEMP / f"ob-mcp-{st.st_dev}-{st.st_ino}"
    endpoint.mkdir(mode=0o700, exist_ok=True)
    assert not endpoint.is_symlink() and endpoint.stat().st_uid == os.geteuid()
    assert endpoint.stat().st_mode & 0o077 == 0 and not list(endpoint.iterdir())
    (d / "endpoint").write_text(str(endpoint))
    executable = app / "Contents/MacOS/OneBoard"
    policy = host_policy(home, endpoint)
    settings = dict(SETTINGS)
    if ui_profile:
        policy, overrides = ui_profile(policy)
        settings.update(overrides)
    cmd = ["sandbox-exec", "-p", policy, executable]
    cmd.extend(
        x for key, v in settings.items() for x in ("-" + key, "YES" if v else "NO")
    )
    env = {
        "HOME": str(home),
        "CFFIXED_USER_HOME": str(home),
        "TMPDIR": str(home / "tmp") + "/",
        "PATH": "/usr/bin:/bin",
    }
    try:
        assert_isolated(home, policy, env)
    except BaseException:
        endpoint.rmdir()
        raise
    with (home / "host.log").open("ab") as log:
        proc = sp.Popen(cmd, cwd=home, env=env, stdout=log, stderr=log)
        try:
            # Cleanup must be able to quit this exact copy even during a slow first launch.
            (d / "host-pid").write_text(str(proc.pid))
            required = [
                str(executable),
                str(home / "Library/Application Support/OneBoard/oneboard.sqlite"),
                "Todo.bundle",
                "TextTools.bundle",
            ]
            deadline = time.monotonic() + 27
            while True:
                assert proc.poll() is None, "isolated host startup"
                try:
                    maps = sp.check_output(
                        ["lsof", "-wnP", "-p", str(proc.pid)], text=True, timeout=6
                    )
                except sp.TimeoutExpired:
                    if time.monotonic() >= deadline:
                        raise
                    continue
                assert str(PLUGINS.parent) + "/" not in maps
                if all(path in maps for path in required):
                    break
                if time.monotonic() >= deadline:
                    raise TimeoutError(
                        "Waiting for the isolated database and signed plugin images"
                    )
                time.sleep(0.25)
            if enabled:
                for _ in range(50):
                    if (endpoint / "stdio").is_socket():
                        break
                    time.sleep(0.1)
                assert (endpoint / "stdio").is_socket()
            else:
                assert not (endpoint / "stdio").exists()
            if not previous and not enabled:
                bridge = app / "Contents/Helpers/OneBoardMCP"
                request = {"jsonrpc": "2.0", "id": 1, "method": "ping"}
                reply = sp.run(
                    [bridge],
                    capture_output=True,
                    input=json.dumps(request) + "\n",
                    timeout=8,
                    text=True,
                    env=env,
                )
                assert json.loads(reply.stdout)["error"]["code"] == -32001
            yield endpoint
        finally:
            if proc.poll() is None:
                try:
                    ax(d, "quit")
                    proc.wait(timeout=8)
                except (ValueError, sp.TimeoutExpired):
                    proc.terminate()
                    proc.wait(timeout=5)
            assert not (endpoint / "stdio").exists(), "stale listener"
            endpoint.rmdir()


def run_case(d, case):
    print("BEGIN", case, flush=True)
    cmd = [sys.executable, "-B", d / (case + ".py")]
    process = sp.Popen(
        cmd,
        cwd=ROOT,
        start_new_session=True,
        env={"PATH": os.environ["PATH"], "HOME": str(Path.home()), "PYTHONUTF8": "1"},
    )
    try:
        code = process.wait(timeout=175)
    finally:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            process.wait(timeout=7)
    assert code == 0, f"{case} did not complete"


def recover(d, name):
    text = ax(d, "dump=access.")
    for button in ("access.refuse", "access.reject", "access.disconnectAll"):
        if button in text:
            ax(d, "press=" + button)
            text = ax(d, "dump=access.")
    for key in PROFILES:
        if ("access.remove." + key) in text:
            ax(d, "press=access.remove." + key, "wait=0.6")
            text = ax(d, "dump=access.")
    for key, path in PROFILES.items():
        home = d / "home-test"
        file = home / path
        if key != "codex":
            alias = Path(path).parts[0]
            assert (home / alias).is_symlink()
            assert (home / alias).resolve() == home / "profiles" / alias[1:]
        assert file.read_bytes() == (home / (key + ".before")).read_bytes()
        assert file.stat().st_mode & 0o777 == (0o644 if key == "antigravity" else 0o600)
    assert "access.revoke" not in ax(d, "dump=access.")


def remembered_creation(d, home):
    if "access.restoreBasic" in ax(d, "dump=access."):
        ax(d, "press=access.restoreBasic")
    app = home / "OneBoard.app"
    cmd = [home / "mcp-signed", app]
    env = {"PATH": "/usr/bin:/bin", "FIXTURE_SCENARIO": "remember"}
    proc = sp.Popen(cmd, cwd=ROOT, env=env, stdin=sp.PIPE, stdout=sp.PIPE, text=True)
    try:
        import select
        assert select.select([proc.stdout], [], [], 12)[0]
        assert proc.stdout.readline().strip() == "remember"
        ax(d, "press=access.manage", "press=access.tool.todo.get",
           "press=access.tool.todo.set_completed",
           "press=access.rememberCreate", "press=access.grant")
        proc.communicate("go\n", timeout=12)
        assert proc.returncode == 0
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=5)


def formats(home):
    """Count committed formats in the private host, independently of the client response."""
    path = (
        home / "Library/Application Support/com.oneboard.mac.ToolAccess/access-v1.json"
    )
    if not path.exists():
        return 0
    data = json.loads(path.read_bytes())
    return sum(
        row["action"] == "text.format_json"
        and row["decision"] == "allow"
        and row["outcome"] == "OK"
        for row in data["activity"]
    )


def audit(home):
    folder = home / "Library/Application Support/com.oneboard.mac.ToolAccess"
    file = folder / "access-v1.json"
    raw = file.read_bytes()
    data = json.loads(raw)
    assert not data["enabled"] and not data.get("creators")
    assert {"domain", "enabled", "activity"} <= set(data) <= {
        "domain", "enabled", "activity", "creators", "blocked", "blockAnonymous"
    }
    for row in data["activity"]:
        assert set(row) == {
            "id",
            "subject",
            "action",
            "decision",
            "time",
            "elapsedMS",
            "outcome",
        }
    for marker in (
        b"m3-no-real-data-462",
        b"m3-temporary-authorization-item",
        b"m3-peer-authorization-item",
        b"m3-changed-not-approved",
        b"m3-local-only",
        b"OneBoard-M3",
        b"fixture-not-a-key",
        b"ignored-display-name",
    ):
        assert marker not in raw and marker not in (home / "host.log").read_bytes()
    print("Audit fields and log redaction passed", len(data["activity"]), flush=True)
    return data["activity"]


def main():
    if not __debug__:
        raise RuntimeError("run with assertions enabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=Path("/Applications/OneBoard.app"))
    parser.add_argument(
        "--previous-app",
        type=Path,
        help="Old signed bundle for offline rollback in the same test HOME",
    )
    parser.add_argument(
        "--cases",
        nargs="+",
        choices=["sdk", "signed", "settings", "lifetime", *APPS],
        default=["sdk", "signed", "settings"],
    )
    args = parser.parse_args()
    if len(set(args.cases)) != len(args.cases):
        parser.error("Choose distinct cases")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    os.umask(0o077)
    WORK.mkdir(exist_ok=True)
    assert WORK.resolve() == WORK
    original = fingerprints()
    failures = []
    with tempfile.TemporaryDirectory(dir=WORK, prefix="mcp-live-") as tmp:
        d = Path(tmp)
        home = prepare(d, args.app)
        build_driver(d, "signed" in args.cases)
        with host(home) as endpoint:
            ax(
                d,
                "open",
                "press=授权",
                "wait=0.3",
                "press=AI 工具访问",
                "wait=0.6",
            )
            assert not (endpoint / "stdio").exists()
            for name in args.cases:
                if name in ("sdk", "signed", "lifetime"):
                    if not (endpoint / "stdio").is_socket():
                        ax(d, "press=access.configure.codex", "wait=0.9")
                        assert (endpoint / "stdio").is_socket()
                        assert "暂无连接" in ax(d, "dump=暂无连接")
                else:
                    if "access.remove.codex" in ax(d, "dump=access."):
                        ax(d, "press=access.remove.codex", "wait=0.8")
                    assert not (endpoint / "stdio").exists()
                try:
                    before_calls = formats(home)
                    if name in APPS:
                        info = (
                            Path("/Applications")
                            / (APPS[name] + ".app")
                            / "Contents/Info.plist"
                        )
                        print(
                            name,
                            "version",
                            plistlib.loads(info.read_bytes())[
                                "CFBundleShortVersionString"
                            ],
                            flush=True,
                        )
                    run_case(d, name)
                    if name in APPS or name == "sdk":
                        # Both sessions must have exactly one successful format each.
                        # Check again after shutdown for any late unauthorized call.
                        until = time.monotonic() + 3
                        while (
                            formats(home) < before_calls + 2
                            and time.monotonic() < until
                        ):
                            time.sleep(0.1)
                        assert formats(home) == before_calls + 2, (
                            "Unexpected successful calls"
                        )
                        print("Verified format calls", name, 2, flush=True)
                except Exception as exc:
                    failures.append(name)
                    print("FAILED", name, type(exc).__name__, flush=True)
                finally:
                    recover(d, name)
                    if "access.restoreBasic" in ax(d, "dump=access."):
                        ax(d, "press=access.restoreBasic")
                    now = fingerprints()
                    if now != original:
                        print(
                            "Concurrent change in real configuration, left intact:",
                            [k for k in PROFILES if now.get(k) != original.get(k)],
                            flush=True,
                        )
                        original = now
                if name not in failures:
                    print("PASS", name, flush=True)
            restart_enabled = "signed" in args.cases and not failures
            if restart_enabled:
                if not (endpoint / "stdio").is_socket():
                    ax(d, "press=access.configure.codex", "wait=0.9")
                remembered_creation(d, home)
            else:
                if "access.remove.codex" in ax(d, "dump=access."):
                    ax(d, "press=access.remove.codex", "wait=0.8")
                assert not (endpoint / "stdio").exists()
        if restart_enabled:
            with host(home, enabled=True) as endpoint:
                for client, scenario in [("mcp-signed-peer", "basic"), ("mcp-signed", "restore")]:
                    sp.run([home / client, home / "OneBoard.app"], cwd=ROOT, check=True, timeout=20,
                           env={"PATH": "/usr/bin:/bin", "FIXTURE_SCENARIO": scenario})
                path = home / "Library/Application Support/OneBoard/oneboard.db"
                with sqlite3.connect("file:" + str(path) + "?mode=ro", uri=True) as db:
                    assert db.execute("SELECT count(*) FROM todos WHERE text='m3-local-only'").fetchone() == (2,)
                ax(d, "open", "press=授权", "wait=0.3", "press=AI 工具访问",
                   "wait=0.5", "press=access.remove.codex", "wait=0.8")
                assert not (endpoint / "stdio").exists()
                print("T12 signed creation restored after restart, peer limited to basic access", flush=True)
        rows = audit(home)
        if not failures:
            expected = 2 * sum(name in APPS or name == "sdk" for name in args.cases)
            assert formats(home) == expected, "Unexpected total successful calls"
        with host(home):
            print("T12 disabled after restart", flush=True)
        if args.previous_app:
            current_app = home / "OneBoard.app"
            original_team = check_signature(current_app, "com.oneboard.mac")
            current_build = int(
                plistlib.loads((current_app / "Contents/Info.plist").read_bytes())[
                    "CFBundleVersion"
                ]
            )
            (home / "OneBoard.app").rename(home / "New.app")
            ditto(args.previous_app, home / "OneBoard.app")
            assert check_signature(current_app, "com.oneboard.mac") == original_team
            previous_build = int(
                plistlib.loads((current_app / "Contents/Info.plist").read_bytes())[
                    "CFBundleVersion"
                ]
            )
            assert 0 < previous_build < current_build, (
                "a distinct older signed release is required"
            )
            with host(home, previous=True):
                print(
                    "T12 previous signed host loaded both plugins without listener",
                    flush=True,
                )
            (home / "OneBoard.app").rename(home / "Previous.app")
            (home / "New.app").rename(home / "OneBoard.app")
            with host(home):
                pass
            assert audit(home) == rows
            print(
                "T12 rollback and upgrade",
                current_build,
                previous_build,
                current_build,
                flush=True,
            )
        if "signed" in args.cases and "signed" not in failures:
            path = home / "Library/Application Support/OneBoard/oneboard.db"
            with sqlite3.connect("file:" + str(path) + "?mode=ro", uri=True) as db:
                assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
                assert db.execute(
                    "SELECT count(*), count(DISTINCT a.subject), count(DISTINCT a.domain),"
                    " count(DISTINCT t.text) FROM todos t JOIN todo_automation_records a"
                    " ON a.todoID=t.id WHERE t.text IN (?,?) AND t.isCompleted=1 AND a.revision=2",
                    ("m3-temporary-authorization-item", "m3-peer-authorization-item"),
                ).fetchone() == (2, 2, 1, 2)
                print(
                    "T12 verified two isolated subjects, records and revisions",
                    flush=True,
                )
    if failures:
        raise RuntimeError("Failed cases: " + ", ".join(failures))
    print("M3 local access suite passed", flush=True)


if __name__ == "__main__":
    main()
