import json
from pathlib import Path

d = Path(__file__).resolve().parent
if (
    not __debug__
    or d.parent.name != ".build-work"
    or not d.name.startswith("mcp-live-")
):
    raise RuntimeError("Use test_mcp_local_access.py in an isolated workspace")
home = Path((d / "host-home").read_text()).resolve()
assert home.parent == d and home.name == "home-test"
locations = {
    "codex": ".codex/config.toml",
    "workbuddy": ".workbuddy/mcp.json",
    "antigravity": ".gemini/config/mcp_config.json",
    "deepseek": ".dsh/profiles/desktop/cordis.patch.yml",
}


def unrelated(owner):
    return dict(
        command="/usr/bin/python3", args=[str(d / "canary.py"), str(home), owner]
    )


if __name__ == "__main__":
    for name, path in locations.items():
        f = home / path
        before = home / (name + ".before")
        if before.exists():
            print("kept", name)
            continue
        assert not f.exists()
        item = unrelated(name)
        if name == "codex":
            text = (
                '# 别的配置\n[mcp_servers.other]\ncommand = "/usr/bin/python3"\nargs = '
                + json.dumps(item["args"], ensure_ascii=False)
                + "\n"
            )
        elif name == "deepseek":
            text = (
                "# 已有的测试服务\n- id: mcp-manager\n  name: '@deepseek-ai/dsh-mcp-manager'\n  config:\n    servers:\n      other: "
                + json.dumps({**item, "transport": "stdio"}, ensure_ascii=False)
                + "\n"
            )
        else:
            text = (
                json.dumps(
                    {"mcpServers": {"other": item}}, ensure_ascii=False, indent=2
                )
                + "\n"
            )
        f.write_text(text)
        f.chmod(0o600 if name != "antigravity" else 0o644)
        before.write_text(text)
        assert f.read_bytes() == before.read_bytes()
