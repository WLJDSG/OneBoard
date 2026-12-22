import asyncio
import json
import shutil

from aiohttp import web
from desktop import ax, config, home, message, revoke
from model import LocalModel, clean, closed, test, verify_json

name = "antigravity"


class AgModel(LocalModel):
    def __init__(self, i):
        super().__init__(name)
        self.state = "discover" if i else "other"
        self.i = i
        self.inventory_checked = False
        self.good = False
        self.denied = False
        self.other = False

    async def answer(self, path, q):
        if "generateContent" not in path and "streamGenerateContent" not in path:
            return None
        result = [
            part["functionResponse"]
            for c in q.get("contents", [])
            for part in c.get("parts", [])
            if "functionResponse" in part
        ]
        last = result[-1].get("response", "") if result else ""
        call = None
        if not self.inventory_checked:
            assert ("oneboard_text_format_json" in json.dumps(q)) == bool(self.i)
            self.inventory_checked = True
            print("Client inventory verified", flush=True)
        if self.state == "discover":
            for _ in range(45):
                if "access.revoke" in await asyncio.to_thread(ax, "dump=access."):
                    break
                await asyncio.sleep(0.2)
            await asyncio.sleep(0.6)
            call = ("oneboard", "oneboard_text_format_json", message(name))
            self.state = "format"
        elif self.state == "format":
            if "OneBoard-M3" in str(last) and name in str(last) and "17" in str(last):
                verify_json(last, name)
                self.good = True
                print("actual tool result found", flush=True)
                await asyncio.to_thread(revoke, name)
                self.state = "revoked"
                call = (
                    "oneboard",
                    "oneboard_text_format_json",
                    {"text": '{"unauthorized":true}'},
                )
        elif self.state == "revoked":
            self.denied = closed(last)
            assert self.denied, "old connection unexpectedly usable"
            self.state = "other"
        if self.state == "other":
            await asyncio.sleep(0.9)
            call = ("other", "other_echo", {})
            self.state = "confirm_other"
        elif self.state == "confirm_other":
            self.other = "isolated-other-ok" in str(last)
            print("other service result verified", self.other, flush=True)
            self.state = "done"
        if self.count > 7:
            return None
        if call:
            server, tool, args = call
            part = {
                "functionCall": {
                    "name": "call_mcp_tool",
                    "args": {"ServerName": server, "ToolName": tool, "Arguments": args},
                }
            }
            # Gemini function-call wire format; the real CLI resolves and runs its own MCP transport.
            v = {
                "candidates": [
                    {
                        "content": {"role": "model", "parts": [part]},
                        "finishReason": "STOP",
                        "index": 0,
                    }
                ],
                "usageMetadata": {
                    "promptTokenCount": 7,
                    "candidatesTokenCount": 6,
                    "totalTokenCount": 13,
                },
            }
            return web.Response(
                body=("data: " + json.dumps(v) + "\r\n\r\n").encode(),
                content_type="text/event-stream",
            )


async def single(i):
    async with AgModel(i) as model:
        settings = {
            "modelProvider": "gemini",
            "permissions": {
                "allow": [
                    "mcp(oneboard/oneboard_text_format_json)",
                    "mcp(other/other_echo)",
                ]
            },
        }
        folder = home / ".gemini/antigravity-cli"
        folder.mkdir(exist_ok=True)
        (folder / "settings.json").write_text(json.dumps(settings))
        args = [
            shutil.which("agy"),
            "--no-server",
            "--settings",
            json.dumps(settings),
            "--disable-slash-commands",
            "--output-format",
            "stream-json",
            "--print-timeout",
            "30s",
            "-p",
            "Use the configured MCP tools for this isolated JSON formatting test.",
        ]
        await test(
            model,
            name,
            args,
            dict(GEMINI_API_KEY="fixture-not-a-key", GOOGLE_GEMINI_BASE_URL=model.url),
        )
        assert (
            model.inventory_checked
            and (not i or model.good and model.denied)
            and model.other
        )


async def main():
    from desktop import restore_basic
    config(name)
    try:
        await single(1)
        restore_basic()
        await single(2)
    finally:
        clean(name)
    await single(0)
    print("Antigravity passed")


if __name__ == "__main__":
    asyncio.run(main())
