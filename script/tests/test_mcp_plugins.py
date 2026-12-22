"""M2. Use development-signed native bundles, the real plugin store and a private SQLite database."""
import argparse
import json
import os
import plistlib
import shutil
import sqlite3
import subprocess as sp
import tempfile
import time
from pathlib import Path

from swift_test_host import link_host
from test_mcp_isolated import ROOT, TESTS, Client, formatting, protocol, transactions

TODO = "com.oneboard.plugin.todo"
TEXT = "com.oneboard.plugin.text-tools"
NICE = ["nice", "-n", "10"]


def copy_plugins(home, plugins):
    assert home.name.startswith("mcp-signed-")
    for plugin in (TODO, TEXT):
        src = plugins / plugin
        manifest = json.loads((src / "manifest.json").read_text())
        assert manifest["id"] == plugin
        bundle = src / manifest["entry"]
        assert bundle.parent == src and bundle.suffix == ".bundle" and not bundle.is_symlink()
        verify(bundle, plugin)
        target = home / "plugins" / plugin
        target.mkdir(parents=True)
        shutil.copy2(src / "manifest.json", target)
        shutil.copytree(bundle, target / bundle.name, symlinks=True)


def verify(path, identifier):
    sp.run(["codesign", "--verify", "--strict", "--deep", path], check=True, timeout=30)
    details = sp.check_output(["codesign", "-dv", path], stderr=sp.STDOUT, text=True, timeout=15)
    if not {"TeamIdentifier=2P7R7KYFWG", "Identifier=" + identifier}.issubset(details.splitlines()):
        raise ValueError("Unexpected signing identity for " + identifier)


def build(home, plugins, identity, application=None):
    assert identity and identity != "-"
    copy_plugins(home, plugins)
    binary = link_host(home, TESTS / "mcp_plugin_host.swift", "MCPPluginFixture", testable=True,
                       extra_sources=[TESTS / "mcp_stdio.swift"])
    app = binary.parents[2]
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if application:
        verify(application, "com.oneboard.mac")
    host_info = plistlib.loads(((application / "Contents/Info.plist") if application else
                                (ROOT / "OneBoard/Resources/Info.plist")).read_bytes())
    for key in ("CFBundleVersion", "CFBundleShortVersionString"):
        info[key] = host_info[key]
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    lib = contents / "Frameworks/OneBoardAutomation.dylib"
    lib.parent.mkdir()
    if application:
        shipped = application / "Contents/Frameworks" / lib.name
        verify(shipped, "com.oneboard.mac.automation")
        shutil.copy2(shipped, lib)
    else:
        shutil.copy2(ROOT / "CoreRust/target/release/liboneboard_ffi.dylib", lib)
        sp.run(["install_name_tool", "-id", "@rpath/OneBoardAutomation.dylib", lib], check=True)
        sp.run(["xcrun", "strip", "-x", lib], check=True)
    for path in ((app,) if application else (lib, app)):
        sp.run(["codesign", "--force", "-s", identity, "--timestamp=none", path], check=True)
        sp.run(["codesign", "--verify", "--strict", "--deep", path], check=True)
    if application:
        assert shipped.read_bytes() == lib.read_bytes()
        print("Verified packaged automation library, build", host_info["CFBundleVersion"])
    return binary


def prepare_upgrade(home, identity):
    incoming = home / "incoming" / TODO
    shutil.copytree(home / "plugins" / TODO, incoming, symlinks=True)
    manifest = json.loads((incoming / "manifest.json").read_bytes())
    base, number = manifest["version"].rsplit(".", 1)
    version = manifest["version"] = base + "." + str(int(number) + 1)
    (incoming / "manifest.json").write_text(json.dumps(manifest))
    bundle = incoming / manifest["entry"]
    plist = bundle / "Contents/Info.plist"
    info = plistlib.loads(plist.read_bytes())
    info["CFBundleShortVersionString"] = version
    plist.write_bytes(plistlib.dumps(info))
    sp.run(["codesign", "--force", "-s", identity, "--timestamp=none", bundle], check=True)
    sp.run(["codesign", "--verify", "--strict", "--deep", bundle], check=True)
    sp.run(["ditto", "-c", "-k", "--keepParent", incoming, home / "upgrade.zip"], check=True)
    (home / "upgrade-version").write_text(version)


def compatibility(binary, previous):
    home = binary.parents[3]
    plugins = home / "plugins"
    if previous:
        current = home / "current"
        plugins.rename(current)
        try:
            copy_plugins(home, previous)
            with Client(binary) as c:
                c.start()
                assert "oneboard_plugin_list" in c.discover()
                assert "oneboard_todo_get" not in c.discover()
                assert all(p["enabled"] for p in c.call("plugin_list")["plugins"])
                c.rpc("tools/call", c.payload("todo_get", id="hidden"), -32602)
        finally:
            if plugins.exists():
                plugins.rename(home / "previous")
            current.rename(plugins)
        print("T08 previous signed packages, original routes available, no inherited tools")
    path = plugins / TODO / "manifest.json"
    original = path.read_bytes()
    manifest = json.loads(original)
    actions = manifest["automation"]["actions"]
    try:
        for version, declared in [(2, actions), (1, actions + ["unknown"]),
                                  (1, [actions[0], actions[0]]), (1, ["text.format_json"]), (1, "todo.get")]:
            manifest["automation"] = dict(contractVersion=version, actions=declared)
            path.write_text(json.dumps(manifest))
            with Client(binary) as c:
                c.start()
                assert {"oneboard_plugin_list", "oneboard_text_format_json"} <= set(c.discover())
                assert "oneboard_todo_create" not in c.discover()
                assert len(c.call("plugin_list")["plugins"]) == 2
    finally:
        path.write_bytes(original)
    print("T08 unsupported, unknown, duplicate, misattributed and malformed declarations hidden")


def database(binary):
    path = binary.parents[3] / "Library/Application Support/OneBoard/oneboard.db"
    assert path.is_file() and path.resolve().is_relative_to(binary.parents[3])
    return sqlite3.connect(path, timeout=1.0)


def stats(c, check=lambda _: True):
    path = c.home / ("stats-" + str(c.process.pid))
    deadline = time.monotonic() + 4
    last = None
    while time.monotonic() < deadline:
        path.unlink(missing_ok=True)
        os.write(c.control, b"S")
        while not path.exists() and time.monotonic() < deadline:
            assert c.process.poll() is None, "plugin host exited"
            time.sleep(0.01)
        last = json.loads(path.read_text())
        if check(last):
            return last
    raise AssertionError(("active/queued mismatch", last))


def rss(c):
    return int(sp.check_output(["ps", "-o", "rss=", "-p", str(c.process.pid)]))


def invalidated(c, keys, code, changed=True):
    pending = set(keys)
    for _ in range(len(keys) + int(changed)):
        message = c.receive()
        if message.get("method") == "notifications/tools/list_changed":
            assert changed
            changed = False
        else:
            pending.remove(message["id"])
            c.check(message["result"], message["id"], code)
    assert not pending and not changed


def busy_and_disabled(binary):
    db = database(binary)
    with Client(binary) as c:
        c.start()
        cursor = c.rpc("tools/list")["nextCursor"]
        baseline = rss(c)
        db.execute("BEGIN IMMEDIATE")
        for i in range(11):
            c.queue("full-" + str(i))
        c.rejected("full-10", "BUSY")
        assert stats(c, lambda s: s[3] == 2) == [1, 2, 8, 2, 10]
        peak = rss(c)
        c.request("notifications/cancelled", {"requestId": "full-5"})
        c.queue("reused")
        c.rpc("ping")
        assert stats(c) == [1, 2, 8, 2, 10]
        os.write(c.control, b"D")
        invalidated(c, ["full-" + str(i) for i in range(10) if i != 5] + ["reused"], "PLUGIN_DISABLED")
        db.rollback()
        assert stats(c) == [1, 0, 0, 2, 0]
        assert c.discover() == [
            "oneboard_plugin_list",
            "oneboard_text_format_json",
            "oneboard_text_transform",
        ]
        c.rpc("tools/list", {"cursor": cursor}, -32602)
        c.rpc("tools/call", c.payload("todo_get", id="stale"), -32602)
        assert not next(p for p in c.call("plugin_list")["plugins"] if p["id"] == TODO)["enabled"]
        c.change(b"E")
        assert "oneboard_todo_get" not in c.discover(), "an old grant followed the re-enabled plugin"
        c.change(b"A")
        assert len(c.discover()) == 7
        print(f"T07/T09 queue 2+8, disabled 10, RSS KiB before/full/idle {baseline}/{peak}/{rss(c)}")
    assert db.execute("SELECT count(*) FROM todos").fetchone() == (1,)
    db.close()


def interrupt(binary, command):
    db = database(binary)
    with Client(binary) as c:
        c.start()
        db.execute("BEGIN IMMEDIATE")
        c.queue("active")
        c.queue("active-2")
        c.queue("queued")
        c.rpc("ping")
        assert stats(c, lambda s: s[3] == 2) == [1, 2, 1, 2, 3]
        keys = ["active", "active-2", "queued"]
        if command == b"R":
            os.write(c.control, b"R")
            invalidated(c, keys, "DENIED")
            assert not c.discover() and stats(c) == [0, 0, 0, 2, 0]
        elif command == b"M":
            os.write(c.control, b"M")
            c.rejected("queued", "BUSY")
            c.queue("pressure")
            c.rejected("pressure", "BUSY")
            for key in keys[:2]:
                c.request("notifications/cancelled", {"requestId": key})
            os.write(c.control, b"N")
            c.rpc("ping")
            assert stats(c) == [1, 0, 0, 2, 0]
        elif command in (b"U", b"V", b"X"):
            os.write(c.control, command)
            invalidated(c, keys, "PLUGIN_DISABLED")
            assert "oneboard_todo_get" not in c.discover()
            if command in (b"V", b"X"):
                c.change(b"A")
                assert "oneboard_todo_get" not in c.discover()
                packages = {p["id"]: p for p in c.call("plugin_list")["plugins"]}
                if command == b"V":
                    assert packages[TODO]["version"] == (c.home / "upgrade-version").read_text()
                    assert not packages[TODO]["enabled"]
                else:
                    assert TODO not in packages
        elif command == b"EOF":
            pass  # Client closes stdin and waits for termination while the database lock is held.
        else:
            raise ValueError(command)
        if command != b"EOF":
            db.rollback()
            c.rpc("ping")
    db.rollback()
    assert db.execute("SELECT count(*) FROM todos").fetchone() == (1,)
    assert db.execute("SELECT count(*) FROM todo_automation_receipts").fetchone() == (3,)
    db.close()
    print("T07/T09 no late write after", command.decode())


def identities(binary, made, cursor):
    for identity in (b"B", b"C"):  # Different subject, then same subject in another domain.
        with Client(binary, identity) as other:
            other.start("2000-01-01")
            other.call("plugin_list", "INVALID_INPUT", cursor=cursor)
            other.call("todo_get", "DENIED", id=made["id"])
            other.call("todo_set_completed", "DENIED", id=made["id"], completed=False,
                       expectedRevision=2, idempotencyKey="done")
    with Client(binary, b"D") as c:
        c.start()
        assert {"oneboard_todo_create", "oneboard_todo_set_completed"}.isdisjoint(c.discover())
        assert c.call("todo_get", id=made["id"])["completed"]
        c.rpc("tools/call", c.payload("todo_create", text="hidden", idempotencyKey="no"), -32602)
    with Client(binary, b"E") as c:
        c.start()
        c.call("todo_create", "DENIED", text="unconfirmed", idempotencyKey="not-approved")
        assert stats(c)[3] == 1


def real_timeout(binary):
    db = database(binary)
    with Client(binary) as c:
        c.start()
        db.execute("BEGIN IMMEDIATE")
        began = time.monotonic()
        for i in range(6):
            c.queue("timeout-" + str(i))
        errors = set()
        pending = set("timeout-" + str(i) for i in range(6))
        for _ in range(6):
            msg = c.receive(timeout=15)
            pending.remove(msg["id"])
            error = json.loads(msg["result"]["content"][0]["text"])["code"]
            assert error in {"BUSY", "TIMEOUT"}
            c.check(msg["result"], msg["id"], error)
            errors.add(error)
        elapsed = time.monotonic() - began
        assert not pending and "TIMEOUT" in errors and 9.8 <= elapsed < 15
        assert stats(c)[:3] == [1, 0, 0]
        db.rollback()
        assert c.rpc("ping") == {}
    assert db.execute("SELECT count(*) FROM todos").fetchone() == (1,)
    db.close()
    print(f"T09 real timeout {elapsed:.2f}s; no late commit")


def simultaneous(binary, made):
    db = database(binary)
    with Client(binary) as a, Client(binary) as b:
        a.start()
        b.start()
        writers = [a, b]
        db.execute("BEGIN IMMEDIATE")
        for c in writers:
            c.request("tools/call", c.payload("todo_create", text="同时写入", idempotencyKey="shared"), "parallel")
            c.rpc("ping")
            assert stats(c, lambda s: s[3] == 1)[1] == 1
        db.rollback()
        first, second = [c.check(c.receive()["result"], "parallel") for c in writers]
        assert first == second
        assert db.execute("SELECT count(*) FROM todos").fetchone() == (2,)
        assert db.execute("SELECT count(*) FROM todos_fts WHERE todos_fts MATCH '同时写入'").fetchone() == (1,)
        for c, key in zip(writers, ("one", "two")):
            c.request("tools/call", c.payload("todo_set_completed", id=first["id"], completed=True,
                                             expectedRevision=1, idempotencyKey=key), "race")
        replies = [c.receive()["result"] for c in writers]
        assert sum(not r["isError"] for r in replies) == 1
        for r in replies:
            if r["isError"]:
                a.check(r, "race", "CONFLICT")
            else:
                assert a.check(r, "race") == dict(first, revision=2, completed=True)
        # A pre-automation client can still edit or remove the same ordinary todo.
        with db:
            db.execute("UPDATE todos SET text='本机修改' WHERE text='同时写入'")
        assert a.call("todo_get", id=first["id"])["revision"] == 3
        b.call("todo_set_completed", "CONFLICT", id=first["id"], completed=False, expectedRevision=2,
               idempotencyKey="stale")
        with db:
            db.execute("DELETE FROM todos WHERE text='本机修改'")
        a.call("todo_get", "DENIED", id=first["id"])
        assert b.call("todo_get", id=made["id"])["completed"]
    assert db.execute("SELECT count(*) FROM todo_automation_records").fetchone() == (1,)
    db.close()
    print("T04/T09 simultaneous creation, version conflict, local edit and deletion passed")


def lost_reply_and_rollback(binary):
    """Observe the commit independently, drop the reply, and reuse the same store after a downgrade."""
    home = binary.parents[3]
    db = database(binary)
    args = dict(text="已提交待核对", idempotencyKey="lost-reply")
    with Client(binary) as c:
        c.start()
        c.request("tools/call", c.payload("todo_create", **args), "unread")
        deadline = time.monotonic() + 5
        while True:
            row = db.execute("SELECT r.publicID, a.revision FROM todo_automation_receipts r "
                             "JOIN todo_automation_records a USING(publicID) JOIN todos t ON t.id=a.todoID "
                             "WHERE r.token=? AND t.text=?", (args["idempotencyKey"], args["text"])).fetchone()
            if row is not None:
                break
            assert time.monotonic() < deadline and c.process.poll() is None
            time.sleep(0.01)
        c.process.stdin.close()
        c.process.wait(timeout=5)
        c.process.stdout.read()  # Discard any bytes already in transit, without decoding a response.
    assert row[1] == 1
    previous = home / "previous"
    if previous.is_dir():
        current, saved = home / "plugins", home / "after-commit"
        current.rename(saved)
        previous.rename(current)
        try:
            with Client(binary) as old:
                old.start()
                old_tools = old.discover()
                assert "oneboard_plugin_list" in old_tools and "oneboard_todo_create" not in old_tools
                deadline = time.monotonic() + 4
                while True:
                    os.write(old.control, b"C")
                    old.rpc("ping")
                    if active_count(old) == 1:
                        break
                    assert time.monotonic() < deadline, "previous plugin could not read the committed todo"
                    time.sleep(0.05)
        finally:
            current.rename(previous)
            saved.rename(current)
        print("T08 previous signed plugin read the same upgraded database")
    with Client(binary) as c:
        c.start()
        result = c.call("todo_create", **args)
        assert result == dict(id=row[0], completed=False, revision=1)
        assert c.call("todo_get", id=row[0]) == dict(result, text=args["text"])
        c.call("todo_create", "CONFLICT", **dict(args, text="不同内容"))
    assert db.execute("SELECT count(*) FROM todos WHERE text=?", (args["text"],)).fetchone() == (1,)
    assert db.execute("SELECT count(*) FROM todo_automation_receipts WHERE token='lost-reply'").fetchone() == (1,)
    db.close()
    print("T07 committed write survived EOF, replay returned original ID without duplication")


def receipt_limits(binary, made):
    db = database(binary)
    with db:
        row = db.execute("SELECT subject,domain,action,publicID FROM todo_automation_receipts LIMIT 1").fetchone()
        count = db.execute("SELECT count(*) FROM todo_automation_receipts").fetchone()[0]
        db.executemany("INSERT INTO todo_automation_receipts(subject,domain,action,publicID,token,digest,completed,"
                       "revision,stamp) VALUES(?,?,?,?,?,'test',0,1,?)",
                       [(*row, f"fill-{n}", int(time.time())) for n in range(1000 - count)])
    with Client(binary) as c:
        c.start()
        c.call("todo_create", "BUSY", text="capacity", idempotencyKey="new")
        assert c.call("todo_create", text="待办样例", idempotencyKey="baseline") == made
        with db:
            db.execute("UPDATE todo_automation_receipts SET stamp = ? WHERE token='fill-0'", (int(time.time()) - 86401,))
        assert c.call("todo_create", text="capacity", idempotencyKey="new")["revision"] == 1
    assert db.execute("SELECT count(*) FROM todo_automation_receipts").fetchone() == (1000,)
    assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
    db.close()
    print("T04/T09 replay at 1,000 receipts and 24-hour expiration passed")


def active_count(c):
    return json.loads((c.home / f"summary-{c.process.pid}").read_bytes())["activeCount"]


def check_summary(c, count):
    os.write(c.control, b"C")
    c.rpc("ping")
    assert active_count(c) == count


def exercise(binary):
    with Client(binary) as c:
        c.start()
        before = rss(c)
        os.write(c.control, b"L")
        c.rpc("ping")
        assert stats(c) == [1, 0, 0, 0, 0]
        print(f"T09 32 connection cycles, fifth refused each time, RSS KiB {before}/{rss(c)}")
    with Client(binary) as client:
        client.start()
        tools = client.discover()
        print("Signed directory:", tools, flush=True)
        expected_signed = [
            "oneboard_plugin_list",
            "oneboard_text_format_json",
            "oneboard_text_transform",
            "oneboard_todo_create",
            "oneboard_todo_get",
            "oneboard_todo_list",
            "oneboard_todo_set_completed",
        ]
        assert tools == expected_signed, str(tools)
        cursor = protocol(client, expected_tools=expected_signed)
        formatting(client)
        made, done = transactions(client, on_count=check_summary)
        check_summary(client, 0)
        print("Signed calls OK", flush=True)
    with Client(binary) as restarted:
        restarted.start()
        assert restarted.call("todo_get", id=made["id"]) == dict(done, text="待办样例")
        assert restarted.call("todo_create", text="待办样例", idempotencyKey="baseline") == made
    print("M2 signed host restart passed")
    identities(binary, made, cursor)
    busy_and_disabled(binary)
    for command in (b"R", b"M", b"EOF", b"U", b"V"):
        interrupt(binary, command)
    with Client(binary) as c:
        c.start()
        assert len(c.discover()) == 7
        assert c.call("todo_create", text="待办样例", idempotencyKey="baseline") == made
        assert c.call("todo_get", id=made["id"])["completed"]
    backup = binary.parents[3] / "post-upgrade"
    package = binary.parents[3] / "plugins" / TODO
    shutil.copytree(package, backup, symlinks=True)
    interrupt(binary, b"X")
    assert not package.exists()
    backup.rename(package)
    real_timeout(binary)
    simultaneous(binary, made)
    lost_reply_and_rollback(binary)
    receipt_limits(binary, made)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plugins", type=Path, required=True, help="Parent of the signed Todo and TextTools packages")
    parser.add_argument("--previous-plugins", type=Path, help="Pre-automation provider versions for T08")
    parser.add_argument("--application", type=Path, help="Check the signed library shipped with a OneBoard.app")
    args = parser.parse_args()
    identity = os.environ.get("ONEBOARD_CODESIGN_IDENTITY")
    if not identity or identity == "-":
        parser.error("Set ONEBOARD_CODESIGN_IDENTITY to the development identity used by both bundles.")
    sp.run(NICE + ["swift", "build", "-j", "4", "--disable-sandbox"], cwd=ROOT / "OneBoard", check=True, timeout=600)
    if not args.application:
        sp.run(NICE + ["cargo", "build", "--locked", "--release", "-p", "oneboard-ffi", "-j", "4",
                       "--target-dir", ROOT / "CoreRust/target"], cwd=ROOT / "CoreRust", check=True,
               env=dict(os.environ, MACOSX_DEPLOYMENT_TARGET="15.0", CARGO_PROFILE_RELEASE_STRIP="none"), timeout=300)
    with tempfile.TemporaryDirectory(prefix="mcp-signed-", dir=ROOT / ".build-work") as home:
        binary = build(Path(home), args.plugins, identity, args.application)
        prepare_upgrade(Path(home), identity)
        compatibility(binary, args.previous_plugins)
        exercise(binary)


if __name__ == "__main__":
    main()
