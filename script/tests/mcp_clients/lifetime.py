"""Exercise direct access, simultaneous refresh streams and revocation against the signed helper."""

import json
import select
import socket
import subprocess
import uuid
from contextlib import ExitStack, contextmanager

from desktop import app, ax, ep, check_connection, wait


def send(proc, method, number=None, **params):
    message = dict(jsonrpc="2.0", method=method, params=params)
    if number is not None:
        message["id"] = number
    proc.stdin.write(json.dumps(message).encode() + b"\n")
    proc.stdin.flush()


def receive(proc):
    assert select.select([proc.stdout], [], [], 8)[0]
    return json.loads(proc.stdout.readline())


@contextmanager
def open_stream(marker=None, blocked=False):
    cmd = [app / "Contents/Helpers/OneBoardMCP"]
    if marker:
        cmd.extend(["--client", "codex", "--entry", marker])
    proc = subprocess.Popen(
        cmd, stdin=-1, stdout=-1, stderr=-3, bufsize=0, env={"PATH": "/usr/bin:/bin"}
    )
    try:
        send(
            proc,
            "initialize",
            1,
            protocolVersion="2025-11-25",
            clientInfo={"name": "untrusted", "version": "1"},
            capabilities={},
        )
        if blocked:
            closed(proc)
            yield proc
            return
        assert receive(proc)["result"]["serverInfo"]["name"] == "OneBoard"
        send(proc, "notifications/initialized")
        wait("access.revoke")
        yield proc
    finally:
        proc.stdin.close()
        try:
            proc.wait(timeout=4)
        except subprocess.TimeoutExpired:
            proc.terminate()
            proc.wait(timeout=3)
        proc.stdout.close()


def connected(stream):
    send(stream, "tools/list", 2)
    check_connection("codex", managed=False)
    tools = receive(stream)["result"]["tools"]
    assert {x["name"] for x in tools} == {
        "oneboard_plugin_list",
        "oneboard_host_status",
        "oneboard_host_open",
        "oneboard_host_set_appearance",
        "oneboard_text_format_json",
        "oneboard_text_transform",
        "oneboard_text_open_tool",
        "oneboard_todo_create",
        "oneboard_todo_get",
        "oneboard_todo_list",
        "oneboard_todo_set_completed",
    }


def closed(stream):
    stream.wait(timeout=6)
    assert stream.stdout.read(1) == b""


def main():
    # An ordinary, unsigned socket peer is not the signed bridge.
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as peer:
        peer.settimeout(3)
        peer.connect(str(ep / "stdio"))
        assert not peer.recv(1)
    with open_stream() as manual:
        connected(manual)
    wait("暂无连接")
    marker = str(uuid.uuid4())
    with ExitStack() as stack:
        first = stack.enter_context(open_stream(marker))
        connected(first)
        second = stack.enter_context(open_stream(marker))
        send(
            second,
            "tools/call",
            3,
            name="oneboard_plugin_list",
            arguments={"text": "{}"},
        )
        reply = receive(second)["result"]
        assert reply["isError"] is True and reply["content"][0]["text"] == "INVALID_INPUT"
        connected(second)
        pending = stack.enter_context(open_stream(marker))
        ax("press=access.revoke")
        for stream in [first, second, pending]:
            closed(stream)
        wait("暂无连接")
    with open_stream(str(uuid.uuid4()), blocked=True):
        pass
    with open_stream(blocked=True):
        pass
    ax("press=access.restoreBasic")
    with open_stream() as restored:
        connected(restored)
    print("Unsigned peer, manual access, group revocation and explicit restore passed", flush=True)


if __name__ == "__main__":
    main()
