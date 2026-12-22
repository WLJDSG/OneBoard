import asyncio
from pathlib import Path

from desktop import ax, config, home, message, revoke
from model import LocalModel, chunks, clean, closed, verify_json
from wb_sdk import drive

wb = Path(
    "/Applications/WorkBuddy.app/Contents/Resources/app.asar.unpacked/cli/bin/codebuddy"
)
name = "workbuddy"
fmt = "mcp__oneboard__oneboard_text_format_json"
other = "mcp__other__other_echo"


class WBModel(LocalModel):
    def __init__(self, i):
        super().__init__(name)
        self.state = "discover" if i else "discover_other"
        self.i = i
        self.good = False
        self.denied = False
        self.other = False

    async def answer(self, path, q):
        if "/chat/completions" not in path:
            return None
        print("WorkBuddy local model step", self.state, flush=True)
        result = [m.get("content") for m in q["messages"] if m["role"] == "tool"]
        last = result[-1] if result else ""
        call = None
        if self.state.startswith("discover"):
            if self.i:
                for _ in range(50):
                    if "access.revoke" in await asyncio.to_thread(ax, "dump=access."):
                        break
                    await asyncio.sleep(0.2)
            await asyncio.sleep(0.7)
            call = ("ToolSearch", {"tool_names": [fmt, other] if self.i else [other]})
            self.state = "found"
        elif self.state == "found":
            assert other in str(last) and (fmt in str(last)) == bool(self.i)
            if self.i:
                call = ("DeferExecuteTool", {"toolName": fmt, "params": message(name)})
                self.state = "format"
            else:
                self.state = "other"
        elif self.state == "format":
            if "OneBoard-M3" in str(last) and name in str(last) and "17" in str(last):
                verify_json(last, name)
                self.good = True
                print("actual tool result found", flush=True)
                await asyncio.to_thread(revoke, name)
                self.state = "revoked"
                call = (
                    "DeferExecuteTool",
                    {"toolName": fmt, "params": {"text": '{"unauthorized":true}'}},
                )
        elif self.state == "revoked":
            self.denied = closed(last)
            assert self.denied, "old connection unexpectedly usable"
            self.state = "other"
        if self.state == "other":
            call = ("DeferExecuteTool", {"toolName": other, "params": {}})
            self.state = "confirm_other"
        elif self.state == "confirm_other":
            self.other = "isolated-other-ok" in str(last)
            print("other service result verified", self.other, flush=True)
            self.state = "done"
        if self.count > 9:
            call = None
        return chunks(self, call, q)


async def single(i):
    async with WBModel(i) as model:
        args = [
            "/opt/homebrew/bin/node",
            wb,
            "--model",
            "gpt-4o",
            "--output-format",
            "stream-json",
            "--verbose",
            "--print",
            "--input-format",
            "stream-json",
        ]
        await drive(
            model,
            name,
            args,
            dict(
                CODEBUDDY_FORCE_LITE_WB_BUNDLE="1",
                CODEBUDDY_BASE_URL=model.url + "/v1",
                CODEBUDDY_API_KEY="fixture-not-a-key",
                CODEBUDDY_CONFIG_DIR=str(home / ".workbuddy"),
            ),
        )
        assert (not i or model.good and model.denied) and model.other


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
    print("WorkBuddy passed")


if __name__ == "__main__":
    asyncio.run(main())
