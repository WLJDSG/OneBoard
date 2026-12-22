import asyncio
import json
import subprocess
import time
from pathlib import Path

from aiohttp import web
from desktop import (
    assert_config,
    ax,
    config,
    home,
    isolate,
    message,
    check_connection,
    revoke,
    state,
    wait,
)
from fixtures import locations
from model import LocalModel, chunks, clean, closed, test, verify_json

appcli = Path("/Applications/DeepSeek Harness.app/Contents/MacOS/DeepSeek Harness")
dsh = (
    appcli.parents[1]
    / "Resources/app.asar/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js"
)
name = "deepseek"
fmt = "mcp__oneboard__oneboard_text_format_json"
other = "mcp__other__other_echo"


class DSModel(LocalModel):
    def __init__(self, i):
        super().__init__(name)
        self.stage = "call" if i else "other"
        self.i = i
        self.good = False
        self.denied = False
        self.other = False

    async def answer(self, path, q):
        if "/chat/completions" not in path:
            return None
        if not q.get("tools"):
            chunk = {
                "id": "chatcmpl-title",
                "object": "chat.completion.chunk",
                "model": q["model"],
                "created": int(time.time()),
                "choices": [
                    {
                        "index": 0,
                        "delta": {"role": "assistant", "content": "Local test"},
                        "finish_reason": "stop",
                    }
                ],
            }
            return web.Response(
                body=("data: " + json.dumps(chunk) + "\n\ndata: [DONE]\n\n").encode(),
                content_type="text/event-stream",
            )
        defs = {
            t["function"]["name"]: t["function"] for t in q["tools"] if "function" in t
        }
        result = [m.get("content") for m in q["messages"] if m["role"] == "tool"]
        last = result[-1] if result else ""
        call = None
        if self.stage == "call" and fmt in defs:
            await asyncio.sleep(0.85)
            call = (fmt, message(name))
            self.stage = "format"
        elif self.stage == "format":
            if "OneBoard-M3" in str(last) and name in str(last) and "17" in str(last):
                verify_json(last, name)
                self.good = True
                print("actual tool result found", flush=True)
                await asyncio.to_thread(revoke, name)
                self.stage = "revoked"
                call = (fmt, {"text": '{"unauthorized":true}'})
        elif self.stage == "revoked":
            self.denied = closed(last)
            assert self.denied, "old connection unexpectedly usable"
            self.stage = "other"
        if self.stage == "other" and not self.i:
            assert fmt not in defs
            if other not in defs:
                await asyncio.sleep(1.5)
                call = ("working_directory", {})
        if self.stage == "other" and other in defs:
            call = (other, {})
            self.stage = "confirm_other"
        elif self.stage == "confirm_other":
            self.other = "isolated-other-ok" in str(last)
            print("other service result verified", self.other, flush=True)
            self.stage = "done"
        if self.count > 9:
            call = None
        return chunks(self, call, q)


def desktop_profile(enabled, other=True):
    # This DSH release reserves "desktop" for Electron. Its DesktopProjectManager uses
    # the built-in web bundles. Ask the app to compose those bundles with the exact
    # managed overlay without starting another GUI or modifying the profile.
    pre, env, cwd = isolate(name)
    env.update(
        ELECTRON_RUN_AS_NODE="1",
        DSH_HOME=str(home / ".dsh"),
        DSH_TELEMETRY_MODE="DISABLED",
    )
    proc = subprocess.run(
        [
            *pre,
            appcli,
            dsh,
            "--profile",
            "web",
            "--patch",
            home / locations[name],
            "--dump-config",
        ],
        cwd=cwd,
        env=env,
        capture_output=True,
        timeout=15,
    )
    assert proc.returncode == 0, "desktop bundle composition"
    assert (b"OneBoardMCP" in proc.stdout) == enabled
    assert (b"canary.py" in proc.stdout) == other
    print(
        "DeepSeek web bundle with exact desktop overlay verified", enabled, flush=True
    )


def desktop_host(enabled, other=True):
    """Start the installed Desktop Host on its own profile, with no CLI patch flags."""
    pre, env, _ = isolate(name)
    env.update(
        ELECTRON_RUN_AS_NODE="1",
        DSH_HOME=str(home / ".dsh"),
        DSH_TELEMETRY_MODE="DISABLED",
    )
    profile = (home / locations[name]).parent
    manifest = profile / "package.json"
    if not manifest.exists():
        manifest.write_text(
            json.dumps(
                {
                    "name": "dsh-profile-desktop",
                    "private": True,
                    "dependencies": {},
                    "dsh": {
                        "profile": {
                            "bundles": [
                                "@deepseek-ai/dsh-base",
                                "@deepseek-ai/dsh-web-app",
                            ]
                        }
                    },
                }
            )
        )
    runtime = appcli.parents[1] / "Resources/app.asar/dsh"
    entry = runtime / "node_modules/@deepseek-ai/dsh-desktop-host/lib/index.js"
    monitor = home / "deepseek.other"
    initial = monitor.stat().st_size if monitor.exists() else 0
    with (home / "desktop-host.log").open("wb") as log:
        child = subprocess.Popen(
            [*pre, appcli, "--expose-internals", entry, runtime, profile, ""],
            cwd=profile,
            env=env,
            stdout=log,
            stderr=log,
            stdin=subprocess.DEVNULL,
        )
        try:
            deadline = time.monotonic() + 15
            if other:
                while time.monotonic() < deadline:
                    assert child.poll() is None, "Desktop Host startup"
                    if monitor.exists() and b"list" in monitor.read_bytes()[initial:]:
                        break
                    time.sleep(0.2)
                else:
                    raise TimeoutError(
                        "Desktop Host did not discover the other service"
                    )
            if enabled:
                check_connection(name, 8)
                time.sleep(0.6)
                revoke(name)
            else:
                time.sleep(1)
                assert "access.revoke" not in ax("dump=access.")
                assert "access.match" not in ax("dump=access.")
            assert child.poll() is None
            print("DeepSeek Desktop Host auto-discovery verified", enabled, flush=True)
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=6)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait(timeout=4)


def first_install():
    assert_config(name, False)
    file = home / locations[name]
    original = file.read_bytes()
    template = "# Desktop profile\n# 首装预置说明\n[]\n".encode()
    file.write_bytes(template)
    ax("press=access.scan", "wait=0.6")
    state(name, "已安装，未配置")
    try:
        ax("press=access.configure." + name)
        state(name, "已配置，未连接")
        assert file.read_bytes().startswith(template.split(b"[]")[0])
        desktop_profile(True, other=False)
        desktop_host(True, other=False)
    finally:
        if "access.remove." + name in ax("dump=access."):
            ax("press=access.remove." + name)
            state(name, "已安装，未配置")
        assert file.read_bytes() == template
        desktop_profile(False, other=False)
        file.write_bytes(original)
        ax("press=access.scan", "wait=0.6")
    print(
        "Fresh DeepSeek profile connected, comments and empty array restored", flush=True
    )


async def single(i):
    async with DSModel(i) as model:
        base = home / "dsh-base.yml"
        base.write_text(f"""- insert:
    - id: mcp-manager
      name: '@deepseek-ai/dsh-mcp-manager'
- id: llm-pi-ai
  name: '@deepseek-ai/dsh-llm-pi-ai'
  config:
    providers:
      m3-local:
        apiKeyEnv: M3_FIXTURE_MODEL
        api: openai-completions
        baseURL: {model.url}/v1
        retryPolicy:
          mode: normal
          maxRetries: 0
        models:
          - id: m3-local-only
            name: M3 local
            contextWindow: 262144
- id: agent-default-model
  name: '@deepseek-ai/dsh-agent-default-model'
  config:
    provider: m3-local
    model: m3-local-only
""")
        args = [
            appcli,
            dsh,
            "--profile",
            "headless",
            "--patch",
            base,
            "--patch",
            home / locations[name],
            "--json",
            "Use the configured MCP tools for this isolated formatting test.",
        ]
        await test(
            model,
            name,
            args,
            dict(
                ELECTRON_RUN_AS_NODE="1",
                DSH_HOME=str(home / ".dsh"),
                M3_FIXTURE_MODEL="fixture-not-a-key",
                DSH_TELEMETRY_MODE="DISABLED",
            ),
        )
        assert (not i or model.good and model.denied) and model.other


async def main():
    from desktop import restore_basic
    desktop_profile(False)
    config(name)
    try:
        desktop_profile(True)
        desktop_host(True)
        restore_basic()
        await single(1)
        restore_basic()
        await single(2)
    finally:
        clean(name)
    desktop_profile(False)
    desktop_host(False)
    await single(0)
    restore_basic()
    first_install()
    print("DeepSeek passed")


if __name__ == "__main__":
    asyncio.run(main())
