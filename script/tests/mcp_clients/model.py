import asyncio
import json
import time

from aiohttp import web
from desktop import ax, home, isolate, message, remove, revoke, stopproc


class LocalModel:
    def __init__(self, label):
        self.name = label
        self.app = web.Application(client_max_size=5 * 1024 * 1024)
        self.app.router.add_route("*", "/{tail:.*}", self.handle)
        self.count = 0
        self.runner = web.AppRunner(self.app, access_log=None)

    async def __aenter__(self):
        await self.runner.setup()
        self.site = web.TCPSite(self.runner, "127.0.0.1", 0)
        await self.site.start()
        self.port = self.site._server.sockets[0].getsockname()[1]
        self.url = f"http://127.0.0.1:{self.port}"
        return self

    async def __aexit__(self, *args):
        await self.runner.cleanup()

    async def answer(self, path, q):
        return None

    async def handle(self, request):
        path = request.path
        try:
            q = await request.json()
        except (TypeError, ValueError):
            q = {}
        self.count += 1
        if self.count > 24:
            return web.json_response({"error": "limit"}, status=429)
        if "countTokens" in path:
            return web.json_response({"totalTokens": 32})
        if request.method == "GET" and "models" in path:
            return web.json_response(
                {
                    "data": [{"id": "gpt-4o", "object": "model"}],
                    "models": [
                        {
                            "name": "models/gemini-3-flash-preview",
                            "supportedGenerationMethods": ["generateContent"],
                        }
                    ],
                }
            )
        response = await self.answer(path, q)
        if response is not None:
            return response
        if "generatecontent" in path.lower():
            v = {
                "candidates": [
                    {
                        "content": {
                            "role": "model",
                            "parts": [{"text": "Local probe complete."}],
                        },
                        "finishReason": "STOP",
                        "index": 0,
                    }
                ],
                "usageMetadata": {
                    "promptTokenCount": 5,
                    "candidatesTokenCount": 4,
                    "totalTokenCount": 9,
                },
            }
            if "stream" in path.lower():
                return web.Response(
                    body=("data: " + json.dumps(v) + "\r\n\r\n").encode(),
                    content_type="text/event-stream",
                )
            return web.json_response(v)
        return web.json_response(
            {"error": {"message": "local fixture: no route", "code": "not_found"}},
            status=404,
        )


async def test(model, name, cmd, env_extra):
    pre, env, cwd = isolate(name, localports=[model.port], extra=[cmd[0]])
    env.update(env_extra)
    with (
        (home / (name + ".client.err")).open("wb") as err,
        (home / (name + ".client.out")).open("wb") as out,
    ):
        p = await asyncio.create_subprocess_exec(
            *pre, *cmd, env=env, stdout=out, stderr=err, stdin=-3, cwd=cwd
        )
        try:
            for _ in range(85):
                if p.returncode is not None:
                    break
                controls = await asyncio.to_thread(ax, "dump=access.")
                assert "access.match" not in controls
                if not model.i:
                    assert "access.revoke" not in controls, "removed service still connected"
                await asyncio.sleep(0.22)
            if p.returncode is None:
                raise TimeoutError("client did not exit")
            assert p.returncode == 0, "client failed to exit cleanly"
        finally:
            await stopproc(p)
        print("Client exit", p.returncode, flush=True)


def clean(name):
    if "access.revoke" in ax("dump=access."):
        revoke(name)
    if "access.reject" in ax("dump=access."):
        ax("press=access.reject")
    remove(name)


def verify_json(result, label):
    payload = json.loads(result["output"] if isinstance(result, dict) else result)
    assert (
        json.loads(payload["text"]) == json.loads(message(label)["text"])
        and "\n" in payload["text"]
    )


def closed(result):
    description = str(result).lower()
    return "unauthorized" not in description and any(
        tok in description
        for tok in [
            "failed",
            "error",
            "unavailable",
            "disconnect",
            "not found",
            "not available",
            "unknown",
            "not running",
            "disabled",
            "not connected",
            "closed",
        ]
    )


def chunks(self, call, q):
    chunks = []

    def chunk(delta, reason=None):
        chunks.append(
            {
                "id": "chatcmpl-local" + str(self.count),
                "object": "chat.completion.chunk",
                "model": q["model"],
                "created": int(time.time()),
                "choices": [{"index": 0, "delta": delta, "finish_reason": reason}],
            }
        )

    chunk({"role": "assistant", "content": ""})
    if call:
        tool, args = call
        chunk(
            {
                "tool_calls": [
                    {
                        "index": 0,
                        "id": "call_local_" + str(self.count),
                        "type": "function",
                        "function": {"name": tool, "arguments": json.dumps(args)},
                    }
                ]
            }
        )
        chunk({}, "tool_calls")
    else:
        chunk({"content": "Test completed."})
        chunk({}, "stop")
    payload = (
        "".join("data: " + json.dumps(v) + "\n\n" for v in chunks) + "data: [DONE]\n\n"
    )
    return web.Response(body=payload.encode(), content_type="text/event-stream")
