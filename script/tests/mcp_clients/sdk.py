import asyncio
import json
import re

import anyio
from desktop import app, ax
from mcp import ClientSession, StdioServerParameters, types
from mcp.client.stdio import stdio_client
from mcp.shared.exceptions import McpError

bridge = app / "Contents/Helpers/OneBoardMCP"


async def ui(*args):
    return await asyncio.to_thread(ax, *args)


async def run(i):
    p = StdioServerParameters(
        command=str(bridge), args=[], env={"PATH": "/usr/bin:/bin"}
    )
    exited = False
    async with stdio_client(p) as (r, w):
        async with ClientSession(
            r,
            w,
            client_info=types.Implementation(name="Signed Client Sham", version="1.0"),
        ) as s:
            x = await s.initialize()
            assert x.protocolVersion in ["2025-11-25", "2025-06-18"]
            assert not re.search(r"\d{6}", x.instructions)
            assert "未验证客户端" in await ui("dump=未验证客户端")
            cards = (await s.list_tools()).tools
            expected_tools = {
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
            assert {t.name for t in cards} == expected_tools, str([t.name for t in cards])
            fmt_tool = next(t for t in cards if t.name == "oneboard_text_format_json")
            sample = {"s": "m3-no-real-data-462", "n": 7}
            response = await s.call_tool(fmt_tool.name, {"text": json.dumps(sample)})
            assert (
                not response.isError
                and json.loads(response.structuredContent["text"]) == sample
            ), str(response.isError)
            plugins = await s.call_tool("oneboard_plugin_list", {})
            assert not plugins.isError, str(plugins.isError)
            status = await s.call_tool("oneboard_host_status", {})
            assert not status.isError and "version" in status.structuredContent, str(status.isError)
            tx = await s.call_tool("oneboard_text_transform", {"op": "sha256", "text": "oneboard"})
            assert not tx.isError and len(tx.structuredContent["text"]) == 64, str(tx.isError)
            for field in (
                "test",
                "grant",
                "reset",
                "developer",
                "fault",
                "cleanup",
                "fixture",
            ):
                invalid = await s.call_tool(fmt_tool.name, {"text": "{}", field: True})
                assert invalid.isError
            for private, params in [
                ("fixture_storage", {}),
                ("fixture_workflow", {}),
                ("example.text_size", {"text": "sample"}),
            ]:
                try:
                    await s.call_tool(private, params)
                except McpError as e:
                    assert e.error.code == -32602
                else:
                    raise ValueError("private tool")
            assert {t.name for t in (await s.list_tools()).tools} == expected_tools
            print(
                "Developer arguments and private fixture tools refused", i, flush=True
            )
            print("authorized format and private tool denial OK", i, flush=True)
            await ui("press=access.revoke" if i == 1 else "press=access.disconnectAll")
            try:
                with anyio.fail_after(3):
                    await s.call_tool(fmt_tool.name, {"text": "{}"})
            except (
                McpError,
                anyio.ClosedResourceError,
                anyio.BrokenResourceError,
                RuntimeError,
                ConnectionError,
            ):
                exited = True
            assert exited
            print("old stream rejected", i, flush=True)


async def main():
    await run(1)
    await ui("press=access.restoreBasic")
    await run(2)


asyncio.run(asyncio.wait_for(main(), timeout=45))
