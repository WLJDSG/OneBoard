"""Build a disposable MCP host, exercise it over stdio, then remove its private store."""
import json
import os
import platform
import select
import sqlite3
import subprocess as sp
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TESTS = Path(__file__).resolve().parent
VERSION = "2025-11-25"
LIMIT = 256 * 1024
CATALOG = json.loads((ROOT / "script/action_catalog.json").read_text())


def build(home):
    core = ROOT / "CoreRust"
    # This disposable binary runs only on the build machine, with its local Rust standard library.
    minimum = platform.mac_ver()[0].split(".")[0] + ".0"
    env = dict(os.environ, MACOSX_DEPLOYMENT_TARGET=minimum)
    nice = ["nice", "-n", "10"]
    cargo = nice + ["cargo", "build", "--locked", "-j", "4", "-p", "oneboard-text-core",
                    "--message-format=json"]
    events = sp.check_output(cargo, cwd=core, env=env, text=True, timeout=180)
    libraries = {}
    for event in map(json.loads, events.splitlines()):
        if event["reason"] == "compiler-artifact":
            for file in event["filenames"]:
                if file.endswith(".rlib"):
                    libraries[event["target"]["name"]] = Path(file)
    lib = home / "libfixture.a"
    rust = nice + ["rustc", "--edition=2021", "--crate-type", "staticlib",
                   TESTS / "mcp_fixture_core.rs", "-o", lib,
                   "-L", f"dependency={libraries['oneboard_contracts'].parent}"]
    for name in ("oneboard_contracts", "oneboard_text_core", "serde_json"):
        rust.extend(["--extern", f"{name}={libraries[name]}"])
    sp.run(rust, env=env, check=True, timeout=90)
    host = ROOT / "OneBoard"
    swift = nice + ["swift", "build", "--package-path", host, "-j", "4", "--disable-sandbox"]
    product = Path(sp.check_output(swift + ["--show-bin-path"], text=True).strip()).resolve()
    if not (product / "GRDB.o").exists() and not (product / "GRDB.build").exists():
        sp.run(swift + ["--target", "GRDB"], check=True, timeout=300)
    objects = [product / "GRDB.o"]
    modules = product
    if not objects[0].exists():
        objects = list((product / "GRDB.build").glob("*.swift.o"))
        modules = product / "Modules"
    sqlite = host / ".build/checkouts/GRDB.swift/Sources/CSQLite"
    sdk = sp.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    binary = home / "FixtureHost"
    sp.run(nice + ["xcrun", "swiftc", "-sdk", sdk, "-j", "4", "-swift-version", "5", "-parse-as-library",
                   "-target", platform.machine() + "-apple-macosx" + minimum, "-I", modules, "-I", sqlite,
                   *objects, host / "Core/Resources/ResourceManager.swift", TESTS / "mcp_stdio.swift", TESTS / "mcp_fixture.swift",
                   lib, "-lsqlite3", "-o", binary], check=True, timeout=120)
    return binary


class Client:
    """The control fd models local approvals. Nothing on stdin can supply an identity."""

    def __init__(self, binary, identity=b"A"):
        read_fd, self.control = os.pipe()
        directory = binary.parents[3] if binary.parent.name == "MacOS" else binary.parent
        self.home = directory
        home = str(directory)
        env = dict(HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home + "/", PATH="/usr/bin:/bin")
        profile = ('(version 1)(allow default)(deny network*)(deny file-write*)'
                   f'(allow file-write* (subpath {json.dumps(home, ensure_ascii=False)}) (literal "/dev/null"))'
                   '(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.securityd"))')
        if binary.parent.name == "MacOS":
            temp = Path(sp.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()).resolve()
            profile += (f'(allow file-write* (subpath "{temp}/TemporaryItems"))'
                        f'(allow file-write* (regex #"^{temp}/oneboard-plugin-stage-[A-Fa-f0-9-]+(/.*)?$"))'
                        f'(deny file-read* (subpath "{Path.home()}/Library/Application Support/OneBoard")'
                        f' (subpath "{Path.home()}/Library/Preferences") (subpath "{Path.home()}/Library/Group Containers"))')
        try:
            self.process = sp.Popen(["sandbox-exec", "-p", profile, binary, str(read_fd)],
                                    cwd=home, pass_fds=(read_fd,), env=env, bufsize=0,
                                    stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.PIPE)
        finally:
            os.close(read_fd)
        os.write(self.control, identity)
        self.buffer = b""
        self.serial = 0

    def __enter__(self):
        return self

    def __exit__(self, kind, *_):
        p = self.process
        p.stdin.close()
        try:
            p.wait(timeout=5)
            if kind is None:
                assert p.returncode == 0 and not self.buffer and not p.stdout.read()
                assert b"fixture-secret" not in p.stderr.read()
        finally:
            os.close(self.control)
            if p.poll() is None:
                p.kill()
                p.wait()
            p.stderr.close()
            p.stdout.close()

    def send(self, data):
        view = memoryview(data)
        while view:
            view = view[os.write(self.process.stdin.fileno(), view):]

    def receive(self, timeout=5):
        output = self.process.stdout
        while b"\n" not in self.buffer:
            assert select.select([output], [], [], timeout)[0], "stdio timeout"
            chunk = os.read(output.fileno(), 16384)
            if not chunk:
                raise RuntimeError(f"fixture closed stdout (exit {self.process.wait(timeout=2)})")
            self.buffer += chunk
            assert len(self.buffer) <= LIMIT + 16384
        line, self.buffer = self.buffer.split(b"\n", 1)
        assert len(line) <= LIMIT
        decoded = json.loads(line.decode("utf8"))
        assert decoded["jsonrpc"] == "2.0"
        return decoded

    def request(self, method, params=None, number=None):
        obj = dict(jsonrpc="2.0", method=method)
        if params is not None:
            obj["params"] = params
        if number is not None:
            obj["id"] = number
        self.send(json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode() + b"\n")

    def rpc(self, method, params=None, error=None):
        self.serial += 1
        self.request(method, params, self.serial)
        result = self.receive()
        assert result["id"] == self.serial
        if error is not None:
            assert result["error"]["code"] == error
        else:
            return result["result"]

    def start(self, version=VERSION):
        self.rpc("tools/list", error=-32002)
        hello = self.rpc("initialize", dict(protocolVersion=version, capabilities={},
                                            clientInfo={"name": "same name", "version": "1"}))
        assert hello["protocolVersion"] == VERSION
        assert hello["capabilities"] == {"tools": {"listChanged": True}}
        self.rpc("tools/list", error=-32002)
        self.request("notifications/initialized")
        assert self.rpc("ping") == {}

    def discover(self):
        tools = []
        cursor = None
        for _ in range(100):
            result = self.rpc("tools/list", {"cursor": cursor} if cursor else {})
            assert len(result["tools"]) <= 2
            for entry in result["tools"]:
                assert set(entry) == {"name", "description", "inputSchema", "outputSchema"}
                assert not entry["inputSchema"]["additionalProperties"]
                assert not entry["outputSchema"]["additionalProperties"]
                tools.append(entry["name"])
            cursor = result.get("nextCursor")
            if not cursor:
                assert tools == sorted(set(tools))
                return tools
        raise AssertionError("pagination did not terminate")

    @staticmethod
    def payload(name, **arguments):
        return {"name": "oneboard_" + name, "arguments": arguments}

    @staticmethod
    def check(result, number, error=None):
        assert result["isError"] == (error is not None)
        assert result["content"][0]["type"] == "text"
        text = json.loads(result["content"][0]["text"])
        if error is not None:
            assert text["code"] == error and text["requestID"] == number
            assert "retryable" in text and "nextStep" in text and "structuredContent" not in result
            return text
        assert text == result["structuredContent"]
        return text

    def call(self, name, error=None, **args):
        response = self.rpc("tools/call", self.payload(name, **args))
        return self.check(response, self.serial, error)

    def change(self, byte):
        os.write(self.control, byte)
        assert self.receive() == {"method": "notifications/tools/list_changed", "jsonrpc": "2.0"}

    def pause(self):
        os.write(self.control, b"P")
        self.rpc("ping")

    def queue(self, key):
        self.request("tools/call", self.payload("todo_create", text="fixture-secret", idempotencyKey=key), key)

    def rejected(self, number, code):
        msg = self.receive()
        assert msg["id"] == number
        self.check(msg["result"], number, code)


def protocol(c, expected_tools=None):
    for line, code in [(b"{", -32700), (b"\xff", -32700), (b"[]", -32600),
                       (b"x" * (LIMIT + 1), -32600), (b'{"jsonrpc":"2.0","id":true,"method":"ping"}', -32600)]:
        c.send(line + b"\n")
        msg = c.receive()
        assert msg["id"] is None and msg["error"]["code"] == code
    frame = b'{"jsonrpc":"2.0","id":"fragment","method":"ping"}'
    c.send(frame[:10])
    c.send(frame[10:] + b" " * (LIMIT - len(frame)) + b"\n")
    assert c.receive() == {"jsonrpc": "2.0", "id": "fragment", "result": {}}
    c.rpc("not-supported", error=-32601)
    c.rpc("tools/call", c.payload("fake"), -32602)
    c.rpc("tools/call", dict(c.payload("todo_create"), owner="A"), -32602)
    c.rpc("tools/list", {"cursor": "invented"}, -32602)
    rules = CATALOG["requiresConsent"]
    expected = sorted(rules)
    assert {"oneboard_text_format_json", "oneboard_plugin_list", "oneboard_host_status", "oneboard_text_transform"} <= {
        key for key, rule in rules.items() if rule["basicAccess"]
    }
    assert not rules["oneboard_plugin_list"]["verifiedOnly"]
    assert {key for key, rule in rules.items() if rule["rememberLocalCreation"]} == {"oneboard_todo_create"}
    assert rules["oneboard_todo_create"]["confirmSyncedWrite"]
    assert rules["oneboard_todo_set_completed"]["confirmEachWrite"]
    assert not CATALOG["exportedTools"] and len(expected) == 115
    assert c.discover() == (expected_tools if expected_tools is not None else expected) == c.discover()
    first = c.call("plugin_list", limit=1)
    last = c.call("plugin_list", limit=1, cursor=first["nextCursor"])
    assert "nextCursor" not in last
    assert first["plugins"] + last["plugins"] == c.call("plugin_list")["plugins"]
    assert all(set(p) == {"id", "version", "enabled"} for p in c.call("plugin_list")["plugins"])
    for value in (0, 51, True, None):
        c.call("plugin_list", "INVALID_INPUT", limit=value)
    return first["nextCursor"]


def formatting(c):
    text = '{"天气":"晴", "数":[1,2]}'
    assert c.call("text_format_json", text=text, compact=True) == {"text": text.replace(" ", "")}
    pretty = c.call("text_format_json", text=text)["text"]
    assert "\n" in pretty and json.loads(pretty) == json.loads(text)
    edge = '"' + "a" * (65536 - 2) + '"'
    assert c.call("text_format_json", text=edge)["text"] == edge
    for args in [{}, {"text": None}, {"text": " "}, {"text": "{}", "compact": 0},
                 {"text": edge + " "}, {"text": "汉" * 21846}, {"text": "{}", "source": "selection"}]:
        c.call("text_format_json", "INVALID_INPUT", **args)
    bad = c.call("text_format_json", "INVALID_INPUT", text='{"fixture-secret":\n -}')
    assert bad["line"] == 2 and bad["column"] > 0 and "fixture-secret" not in str(bad)


def transactions(c, on_count=None):
    for args in [{}, {"text": " \n "}, {"text": "sample", "source": "clipboard"}, {"text": None}, {"text": "a\0b"}]:
        c.call("todo_create", "INVALID_INPUT", idempotencyKey="baseline", **args)
    data = dict(text="待办样例", idempotencyKey="baseline")
    made = c.call("todo_create", text=" 待办样例\n", idempotencyKey="baseline")
    if on_count:
        on_count(c, 1)
    assert set(made) == {"id", "completed", "revision"} and made["completed"] is False and made["revision"] == 1
    assert c.call("todo_create", **data) == made
    c.call("todo_create", "CONFLICT", text="different", idempotencyKey="baseline")
    assert c.call("todo_get", id=made["id"]) == dict(made, text=data["text"])
    change = dict(id=made["id"], expectedRevision=1, completed=True, idempotencyKey="done")
    for field in ({"completed": 1}, {"expectedRevision": 0}, {"expectedRevision": 2**53}):
        c.call("todo_set_completed", "INVALID_INPUT", **dict(change, **field))
    done = c.call("todo_set_completed", **change)
    if on_count:
        on_count(c, 0)
    assert done == dict(made, completed=True, revision=2)
    assert c.call("todo_set_completed", **change) == done
    c.call("todo_set_completed", "CONFLICT", **dict(change, idempotencyKey="other"))
    c.call("todo_set_completed", "CONFLICT", **dict(change, completed=False))
    assert c.call("todo_set_completed", **dict(change, expectedRevision=2, idempotencyKey="same")) == done
    assert c.call("todo_get", id=made["id"]) == dict(done, text=data["text"])
    return made, done


def revocation(c, cursor):
    tools_cursor = c.rpc("tools/list")["nextCursor"]
    c.pause()
    for i in range(9):
        c.queue(f"full-{i}")
    c.rejected("full-8", "BUSY")
    c.request("notifications/cancelled", {"requestId": "full-0"})
    c.queue("reused-slot")
    c.rpc("ping")
    c.change(b"R")
    for i in range(1, 8):
        c.rejected(f"full-{i}", "DENIED")
    c.rejected("reused-slot", "DENIED")
    assert c.discover() == []
    c.rpc("tools/call", c.payload("todo_get", id="fake"), -32602)
    c.rpc("tools/list", {"cursor": tools_cursor}, -32602)
    c.change(b"A")
    c.queue("disabled")
    c.rpc("ping")
    c.change(b"D")
    c.rejected("disabled", "PLUGIN_DISABLED")
    disabled_list = c.discover()
    assert {"oneboard_plugin_list", "oneboard_text_format_json"} <= set(disabled_list)
    assert "oneboard_todo_create" not in disabled_list
    c.rpc("tools/call", c.payload("todo_create", text="x", idempotencyKey="never"), -32602)
    c.change(b"A")
    c.queue("upgraded")
    c.rpc("ping")
    c.change(b"U")
    c.rejected("upgraded", "PLUGIN_DISABLED")
    c.queue("timeout")
    c.rpc("ping")
    os.write(c.control, b"T")
    c.rejected("timeout", "TIMEOUT")
    os.write(c.control, b"G")
    c.rpc("ping")
    c.call("plugin_list", "INVALID_INPUT", cursor=cursor)
    c.pause()
    c.queue("disconnect")
    c.rpc("ping")
    # EOF while queued must not commit the pending action.


def verify_database(path):
    with sqlite3.connect(path) as db:
        assert db.execute("SELECT count(*) FROM item").fetchone()[0] == 1
        assert db.execute("SELECT count(*) FROM receipt").fetchone()[0] == 3
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
    db.close()


def capacity(binary, path):
    with sqlite3.connect(path) as db:
        count = db.execute("SELECT count(*) FROM receipt WHERE owner='65'").fetchone()[0]
        db.executemany("INSERT INTO receipt VALUES('65','todo.create',?,'fixture',X'7B7D',strftime('%s','now'))",
                       [(f"capacity-{i}",) for i in range(1000 - count)])
    with Client(binary) as c:
        c.start()
        c.call("todo_create", "BUSY", text="capacity", idempotencyKey="new")
        assert c.call("todo_create", text="待办样例", idempotencyKey="baseline")["revision"] == 1
        db.execute("UPDATE receipt SET stamp=0 WHERE token='capacity-0'")
        db.commit()
        assert c.call("todo_create", text="capacity", idempotencyKey="new")["revision"] == 1
        assert db.execute("SELECT count(*) FROM receipt WHERE owner='65'").fetchone()[0] == 1000
    db.close()


def exercise(binary):
    path = binary.parent / "fixture.sqlite"
    with Client(binary) as first:
        first.start()
        cursor = protocol(first)
        formatting(first)
        made, done = transactions(first)
        with Client(binary, b"B") as other:
            other.start("2000-01-01")
            other.call("plugin_list", "INVALID_INPUT", cursor=cursor)
            other.call("todo_get", "DENIED", id=made["id"])
            other.call("todo_set_completed", "DENIED", id=made["id"], completed=False,
                       expectedRevision=2, idempotencyKey="done")
        revocation(first, cursor)
    verify_database(path)
    with Client(binary) as restarted:
        restarted.start()
        assert restarted.call("todo_get", id=made["id"]) == dict(done, text="待办样例")
        assert restarted.call("todo_create", text="待办样例", idempotencyKey="baseline") == made
    verify_database(path)
    capacity(binary, path)
    print("MCP fixture passed: 5 tools, T01–T05, two identities, revocation, cancellation, "
          "disable/upgrade, queue limits, timeout, EOF, restart and receipt expiry")


def main():
    work = ROOT / ".build-work"
    work.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="mcp-", dir=work) as home:
        exercise(build(Path(home)))


if __name__ == "__main__":
    main()
