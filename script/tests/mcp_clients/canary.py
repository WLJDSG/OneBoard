import json
import sys
from pathlib import Path

home = Path(sys.argv[1]).resolve()
assert (
    home.parent.name.startswith("mcp-live-")
    and home.name == "home-test"
    and home.parent == Path(__file__).resolve().parent
)
name = sys.argv[2]
assert name in ["codex", "antigravity", "workbuddy", "deepseek"]


def note(op):
    with (home / (name + ".other")).open("a") as out:
        print(op, file=out)


for line in sys.stdin:
    try:
        obj = json.loads(line)
        m = obj.get("method")
        if "id" not in obj:
            continue
        if m == "initialize":
            result = {
                "protocolVersion": obj["params"]["protocolVersion"],
                "serverInfo": {"name": "isolated-echo", "version": "1.0"},
                "capabilities": {"tools": {}},
            }
            note("initialize")
        elif m == "tools/list":
            result = {
                "tools": [
                    {
                        "name": "other_echo",
                        "description": "Local fixture to check unchanged service",
                        "inputSchema": {"type": "object", "properties": {}},
                    }
                ]
            }
            note("list")
        elif m == "tools/call":
            assert obj["params"]["name"] == "other_echo" and not obj["params"].get(
                "arguments"
            )
            result = {"content": [{"type": "text", "text": "isolated-other-ok"}]}
            note("call")
        else:
            result = {}
        print(
            json.dumps({"jsonrpc": "2.0", "id": obj["id"], "result": result}),
            flush=True,
        )
    except Exception:
        break
