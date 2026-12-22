import asyncio
import json

from desktop import ax, home, isolate, message, stopproc


async def drive(model, name, args, env_extra):
    # WorkBuddy creates its own ephemeral loopback relay before calling the fixture.
    # IP connections beyond localhost remain denied by the process profile.
    pre, env, cwd = isolate(name, localports=["*"], extra=[args[0]])
    env.update(env_extra)
    with (home / "wb-sdk.err").open("wb") as err:
        p = await asyncio.create_subprocess_exec(
            *pre,
            *args,
            env=env,
            stdout=-1,
            stderr=err,
            stdin=-1,
            cwd=cwd,
            limit=3000000,
        )

        async def write(q):
            p.stdin.write((json.dumps(q) + "\n").encode())
            await p.stdin.drain()

        async def interact():
            await write(
                {
                    "type": "control_request",
                    "request_id": "m3-init",
                    "request": {"subtype": "initialize", "hooks": {}},
                }
            )
            await asyncio.sleep(0.5)
            await write(
                {
                    "type": "user",
                    "message": {
                        "role": "user",
                        "content": "Run our isolated OneBoard MCP JSON formatting test.",
                    },
                }
            )
            while True:
                data = await asyncio.wait_for(p.stdout.readline(), 23)
                if not data:
                    raise RuntimeError(
                        "WorkBuddy stopped before completing the request"
                    )
                try:
                    j = json.loads(data)
                except ValueError:
                    continue
                ty = j.get("type")
                if ty in ("control_response", "error", "control_request"):
                    print("WorkBuddy control state", ty, flush=True)
                if ty == "error":
                    raise ValueError("WorkBuddy reported a control error")
                if ty == "result":
                    assert j.get("subtype") == "success"
                    print("result", j.get("subtype"))
                    return
                if ty == "control_request":
                    q = j["request"]
                    input = q.get("input", {})
                    tool = q.get("tool_name")
                    if tool == "DeferExecuteTool":
                        tool = input.get("toolName")
                        arg = input.get("params")
                    else:
                        arg = input
                    if tool == "mcp__other__other_echo":
                        assert arg == {}
                    elif tool == "mcp__oneboard__oneboard_text_format_json":
                        assert arg in (
                            message("workbuddy"),
                            {"text": '{"unauthorized":true}'},
                        )
                    else:
                        raise ValueError("unexpected tool")
                    assert q["subtype"] == "can_use_tool"
                    await write(
                        {
                            "type": "control_response",
                            "response": {
                                "subtype": "success",
                                "request_id": j["request_id"],
                                "response": {
                                    "allowed": True,
                                    "tool_use_id": q["tool_use_id"],
                                    "updatedInput": input,
                                },
                            },
                        }
                    )

        async def monitor_connections():
            for _ in range(65):
                if p.returncode is not None:
                    return
                controls = await asyncio.to_thread(ax, "dump=access.")
                assert "access.match" not in controls
                if not model.i:
                    assert "access.revoke" not in controls, "removed service still connected"
                await asyncio.sleep(0.2)

        task = asyncio.create_task(monitor_connections())
        try:
            await asyncio.wait_for(interact(), 31)
        finally:
            if not task.done():
                task.cancel()
            try:
                await task
            except asyncio.CancelledError:
                if not task.cancelled():
                    raise
            finally:
                await stopproc(p)
        print("WorkBuddy exit", p.returncode, flush=True)
