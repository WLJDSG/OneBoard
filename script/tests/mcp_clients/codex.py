import asyncio
import json

from desktop import (
    ax,
    config,
    home,
    isolate,
    message,
    check_connection,
    remove,
    revoke,
    restore_basic,
    stopproc,
    verify_result,
)

exe = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"


async def session(roundnum):
    pre, env, cwd = isolate("codex")
    env.update(CODEX_HOME=str(home / ".codex"))
    with (home / "codex.err").open("wb") as err:
        p = await asyncio.create_subprocess_exec(
            *pre,
            exe,
            "app-server",
            "--listen",
            "stdio://",
            stdin=-1,
            stdout=-1,
            stderr=err,
            limit=5000000,
            cwd=cwd,
            env=env,
        )
        num = 0

        async def rpc(method, params, notice=False, deny=False):
            nonlocal num
            num += 1
            request = dict(method=method, params=params)
            if not notice:
                request["id"] = num
            p.stdin.write((json.dumps(request) + "\n").encode())
            await p.stdin.drain()
            if notice:
                return
            while True:
                data = await asyncio.wait_for(p.stdout.readline(), 28)
                assert data, "server stopped"
                event = json.loads(data)
                if event.get("id") == num:
                    if "error" in event:
                        if deny:
                            print(
                                "revoked old connection denied via Codex",
                                event["error"]["code"],
                                flush=True,
                            )
                            return
                        raise ValueError("rpc failure")
                    result = event["result"]
                    if deny:
                        assert result.get("isError")
                    return result

        try:
            await rpc(
                "initialize",
                dict(
                    clientInfo=dict(
                        name="oneboard_local_check", title="Local test", version="1"
                    ),
                    capabilities=dict(experimentalApi=True),
                ),
            )
            await rpc("initialized", {}, True)
            print("Codex app-server initialized", roundnum, flush=True)
            connection_task = (
                asyncio.create_task(asyncio.to_thread(check_connection, "codex", 19))
                if roundnum
                else None
            )
            response = await rpc(
                "thread/start",
                dict(
                    cwd=str(cwd),
                    ephemeral=True,
                    approvalPolicy="never",
                    sandbox="read-only",
                ),
            )
            tid = response["thread"]["id"]
            print("temporary thread started", flush=True)

            async def inventory():
                # Some app-server releases refresh the catalog in a second, short-lived stream.
                pending = asyncio.create_task(
                    rpc("mcpServerStatus/list", dict(threadId=tid))
                )
                while not pending.done():
                    await asyncio.sleep(0.15)
                status = await pending
                rows = [
                    r for r in status["data"] if r.get("name") in ["oneboard", "other"]
                ]
                print(
                    [
                        (
                            v.get("name"),
                            v.get("status"),
                            sorted((v.get("tools") or {}).keys()),
                        )
                        for v in rows
                    ],
                    flush=True,
                )
                return {v["name"]: v for v in rows}

            if connection_task:
                await connection_task
            for _ in range(4):
                found = await inventory()
                if all(
                    found.get(n, {}).get("tools")
                    for n in (["other", "oneboard"] if roundnum else ["other"])
                ):
                    break
                await asyncio.sleep(0.6)

            async def call(tool, params, deny=False):
                return await rpc(
                    "mcpServer/tool/call",
                    dict(
                        server="oneboard" if tool.startswith("oneboard") else "other",
                        threadId=tid,
                        tool=tool,
                        arguments=params,
                    ),
                    deny=deny,
                )

            if not roundnum:
                assert "oneboard" not in found
            else:
                assert "oneboard_text_format_json" in found["oneboard"]["tools"]
                assert "oneboard_plugin_list" in found["oneboard"]["tools"]
                assert "oneboard_host_status" in found["oneboard"]["tools"]
                assert "oneboard_text_transform" in found["oneboard"]["tools"]
                result = await call("oneboard_text_format_json", message("codex"))
                verify_result(result, "codex")
                await asyncio.to_thread(revoke, "codex")
                await call("oneboard_text_format_json", message("codex"), deny=True)
            assert "isolated-other-ok" in str(await call("other_echo", {}))
            print("other service live", flush=True)
        finally:
            await stopproc(p)


async def main():
    config("codex")
    try:
        await session(1)
        restore_basic()
        await session(2)
    finally:
        if "access.revoke" in ax("dump=access."):
            revoke("codex")
        if "access.reject" in ax("dump=access."):
            ax("press=access.reject")
        remove("codex")
    await session(0)
    print("Codex passed", flush=True)


asyncio.run(main())
