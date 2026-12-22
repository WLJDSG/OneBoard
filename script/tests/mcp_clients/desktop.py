import asyncio
import json
import re
import subprocess as sp
import time
from pathlib import Path

from fixtures import d, home, locations

app = Path((d / "host-path").read_text())
ep = Path((d / "endpoint").read_text())
repo = d.parents[1]
tmp = Path(
    sp.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
).resolve()


def guard():
    assert (
        home == Path((d / "host-home").read_text())
        and home.parent == d
        and app.resolve() == home / "OneBoard.app"
    )


def isolate(name, localports=(), extra=()):
    guard()
    local = home / "work" / name
    local.mkdir(parents=True, exist_ok=True)
    allow = "".join(
        f'(allow network-outbound (remote ip "localhost:{p}"))\n' for p in localports
    )
    allow += "\n".join(
        f"(allow file-read* file-read-data (literal {json.dumps(str(x), ensure_ascii=False)}))"
        for path in extra
        for x in {Path(path), Path(path).resolve()}
    )
    forbid = [
        "Library/Mobile Documents",
        "Library/CloudStorage",
        "Library/Application Support/OneBoard",
        "Library/Group Containers",
        "Library/Preferences",
        "Library/Application Support/com.oneboard.mac.ToolAccess",
        ".dsh",
        ".codex",
        ".workbuddy",
        ".gemini",
        "Library/Application Support/WorkBuddy",
        "Library/Application Support/Antigravity",
        "Library/Application Support/DeepSeek Harness",
        "Library/Keychains",
        ".ssh",
    ]
    protected = {
        target
        for path in forbid
        for target in (Path.home() / path, (Path.home() / path).resolve())
    }
    denied = " ".join(
        f"(subpath {json.dumps(str(target), ensure_ascii=False)})"
        for target in sorted(protected)
    )
    rules = f"""(version 1)
(allow default)
(deny network-outbound (remote ip "*:*"))
(deny file-write*)
(allow file-write* (subpath "{home}") (literal "/dev/null") (subpath "{tmp}/TemporaryItems") (literal "/dev/tty"))
(deny file-read-data (require-all (vnode-type REGULAR-FILE)
    (require-any (subpath "{Path.home()}") (subpath "{d.parent}"))))
(allow file-read-data (subpath "{d}"))
(deny file-read* {denied})
(deny mach-lookup (global-name "com.apple.securityd") (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon"))
(deny user-preference-write)
(deny mach-lookup (global-name "com.apple.cloudd") (global-name "com.apple.CalendarAgent") (global-name "com.apple.pboard"))
{allow}"""
    env = {
        "HOME": str(home),
        "CFFIXED_USER_HOME": str(home),
        "TMPDIR": str(home / "tmp") + "/",
        "PATH": "/usr/bin:/bin:/opt/homebrew/bin",
        "LANG": "en_US.UTF-8",
        "TERM": "dumb",
        "NO_COLOR": "1",
    }
    return ["sandbox-exec", "-p", rules], env, local


def ax(*args, timeout=7):
    guard()
    result = sp.run(
        [d / "keys", *args], capture_output=True, text=True, timeout=timeout, cwd=repo
    )
    if result.returncode:
        reason = next(
            (s for s in result.stderr.splitlines() if s.startswith("driver: ")),
            f"driver exit {result.returncode}",
        )
        raise ValueError(f"Isolated control {args[-1]} failed ({reason})")
    return result.stdout


def wait(s, seconds=10):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        if s in ax("dump=" + s):
            return
        time.sleep(0.1)
    raise ValueError("not found " + s)


def assert_config(name, expected):
    guard()
    f = home / locations[name]
    assert f.stat().st_mode & 0o777 == (0o644 if name == "antigravity" else 0o600)
    if expected:
        text = f.read_text()
        assert "other" in text and "OneBoardMCP" in text and "--client" in text
    else:
        assert f.read_bytes() == (home / (name + ".before")).read_bytes(), (
            name + " config did not restore"
        )


def state(name, expected):
    identifier = "access.state." + name
    until = time.monotonic() + 4
    while time.monotonic() < until:
        if any(
            identifier in line and expected in line
            for line in ax("dump=" + identifier).splitlines()
        ):
            return
        time.sleep(0.12)
    raise ValueError("unexpected client status for " + name + ", expected " + expected)


def config(name):
    assert_config(name, False)
    state(name, "已安装，未配置")
    ax("press=access.configure." + name)
    wait("access.remove." + name)
    state(name, "已配置，未连接")
    assert_config(name, True)
    print(name, "configured from native UI, original service retained", flush=True)


def remove(name):
    guard()
    ax("press=access.remove." + name)
    wait("access.configure." + name)
    state(name, "已安装，未配置")
    assert_config(name, False)
    print(name, "removed from native UI, bytewise restored", flush=True)


def check_connection(name, waittime=25, managed=True):
    wait("access.revoke", waittime)
    assert "access.pairingCode" not in ax("dump=access.")
    verified = "身份已验证" in ax("dump=身份已验证")
    assert "access.grant" not in ax("dump=access.grant")
    if managed:
        state(name, "已连接")
    print(
        name,
        "direct access, "
        + (
            "verified signature"
            if verified
            else "unverified identity, session format only"
        ),
        flush=True,
    )


def revoke(name):
    ax("press=access.revoke")
    wait("暂无连接")
    state(name, "已配置，未连接")
    wait("access.restoreBasic")
    print(name, "revoked from UI", flush=True)


def restore_basic():
    wait("access.restoreBasic")
    ax("press=access.restoreBasic")
    assert "access.restoreBasic" not in ax("dump=access.")


def message(label):
    return {"text": json.dumps({"test": "OneBoard-M3", "source": label, "n": 17})}


def verify_result(response, label):
    assert not response.get("isError")
    payload = response.get("structuredContent") or json.loads(
        response["content"][0]["text"]
    )
    assert (
        json.loads(payload["text"]) == json.loads(message(label)["text"])
        and "\n" in payload["text"]
    )
    print(label, "actual formatted JSON verified", flush=True)


async def stopproc(p):
    if p.stdin:
        p.stdin.close()
    try:
        await asyncio.wait_for(p.wait(), 4)
    except asyncio.TimeoutError:
        p.terminate()
        try:
            await asyncio.wait_for(p.wait(), 4)
        except asyncio.TimeoutError:
            p.kill()
            await p.wait()
