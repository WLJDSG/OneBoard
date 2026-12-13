"""OneBoard's mitmproxy adapter. Private stdio protocol, no HTTP control server."""
import asyncio
import base64
import fnmatch
import json
import os
import re
import sys
import time
import zlib
import queue
import threading
from mitmproxy import ctx, http, connection

BODY_LIMIT = 256 * 1024
MAX_FLOWS = 1000

_events = queue.Queue(maxsize=16)
_control = queue.Queue(maxsize=64)
_dropped = 0

def _write_events():
    global _dropped
    while True:
        try:
            try: data = _control.get_nowait()
            except queue.Empty: data = _events.get(timeout=0.1)
            sys.stdout.write(data + '\n'); sys.stdout.flush()
            if _dropped:
                count = _dropped; _dropped = 0
                sys.stdout.write(json.dumps(dict(event='dropped', count=count)) + '\n'); sys.stdout.flush()
        except queue.Empty: continue
        except (BrokenPipeError, OSError): return

threading.Thread(target=_write_events, daemon=True).start()

def emit(event, **fields):
    global _dropped
    data = json.dumps(dict(event=event, **fields), ensure_ascii=True, separators=(',', ':'))
    if len(data) > 2 * 1024 * 1024:
        _dropped += 1
        return
    try: (_events if event in ('flow', 'stream') else _control).put_nowait(data)
    except queue.Full: _dropped += 1

def headers(value):
    return [{'name': k, 'value': v} for k, v in value.items(multi=True)]

class Capture:
    def __init__(self):
        self.paused = False
        self.rules = []
        self.pending = {}
        self.parent = os.getppid()
        self.input = bytearray()
        self.tasks = []

    def running(self):
        self.loop = asyncio.get_running_loop()
        os.set_blocking(0, False)
        self.loop.add_reader(0, self.read_command)
        self.tasks.append(asyncio.create_task(self.watch_parent()))
        emit('ready', version=1, engine='12.2.3')
        if os.environ.get('ONEBOARD_CERTIFICATE_ONLY') == '1':
            ctx.master.shutdown()

    async def watch_parent(self):
        while True:
            await asyncio.sleep(1)
            if os.getppid() != self.parent:
                ctx.master.shutdown()
                return

    def read_command(self):
        try:
            data = os.read(0, 65536)
            if not data:
                ctx.master.shutdown()
                return
            self.input.extend(data)
            if len(self.input) > 2 * 1024 * 1024:
                self.input.clear()
                emit('error', message='命令超过 2 MB 限制')
                return
            while b'\n' in self.input:
                line, _, tail = self.input.partition(b'\n')
                self.input = bytearray(tail)
                try:
                    command = json.loads(line)
                    self.command(command)
                except Exception as error:
                    emit('error', message='命令失败: ' + str(error)[:300])
        except BlockingIOError:
            pass

    def command(self, c):
        kind = c.get('action')
        if kind == 'pause': self.paused = bool(c.get('value'))
        elif kind == 'stop':
            for flow in list(self.pending.values()): flow.resume()
            ctx.master.shutdown()
        elif kind == 'rules':
            self.rules = c.get('rules', [])[:50]
            emit('rulesApplied', count=len(self.rules))
        elif kind == 'resolve':
            flow = self.pending.pop(c['id'], None)
            if flow:
                if c.get('abort'): flow.kill()
                else:
                    if c.get('body') is not None:
                        target = flow.response if flow.response else flow.request
                        target.text = c['body']
                    flow.resume()
                emit('resolved', id=c['id'])
        elif kind == 'replay':
            source = c['flow']
            request = http.Request.make(source['method'], source['url'],
                base64.b64decode(source.get('requestBody', ''), validate=True),
                [(h['name'].encode(), h['value'].encode()) for h in source['requestHeaders']
                 if h['name'].lower() not in ('content-length', 'transfer-encoding', 'host', 'connection', 'proxy-authorization')])
            # Request.make only updates an existing Host header. The captured
            # header was removed above so an edited URL cannot reuse a stale host.
            # Recreate it from the parsed destination, including IPv6 and ports.
            host = request.host.encode('idna').decode('ascii')
            if ':' in host: host = '[' + host + ']'
            default_port = 443 if request.scheme == 'https' else 80
            request.host_header = host if request.port == default_port else f'{host}:{request.port}'
            client = connection.Client(peername=('127.0.0.1', 0), sockname=('127.0.0.1', 0))
            server = connection.Server(address=(request.host, request.port))
            flow = http.HTTPFlow(client, server)
            flow.request = request
            flow.metadata['oneboard_source'] = source['id']
            flow.metadata['oneboard_replay'] = True
            flow.metadata['oneboard_replay_token'] = c.get('token')
            ctx.master.commands.call('replay.client', [flow])

    def client_connected(self, client):
        allowed = os.environ.get('ONEBOARD_DEVICE_IP', '')
        peer = client.peername[0]
        if allowed and peer not in (allowed, '127.0.0.1', '::1'):
            client.error = 'Device is not allowed by OneBoard'

    def header_rules(self, flow, stage):
        if not flow.metadata.get('oneboard_allowed', True): return
        for rule in self.rules:
            if not rule.get('enabled') or rule.get('stage', 'request') != stage or rule.get('kind') != 'rewrite': continue
            if not fnmatch.fnmatchcase(flow.request.pretty_url, rule.get('pattern', '')): continue
            target = rule.get('target') or 'body'
            value = rule.get('value', '')
            if target == 'url' and stage == 'request':
                if not value.startswith(('http://', 'https://')):
                    emit('error', message='URL 改写只支持 HTTP(S) 地址'); continue
                flow.request.url = value
            elif target == 'header':
                name = rule.get('headerName') or ''
                if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]+", name) or '\r' in value or '\n' in value:
                    emit('error', message='Header 改写名称或值无效'); continue
                message = flow.request if stage == 'request' else flow.response
                message.headers[name] = value
            else: continue
            emit('ruleHit', id=flow.id, rule=rule.get('id',''), kind='rewrite-' + target)

    def requestheaders(self, flow):
        allowed = not ctx.options.allow_hosts or flow.metadata.get('oneboard_replay', False) or any(re.search(pattern, flow.request.host + ':' + str(flow.request.port)) for pattern in ctx.options.allow_hosts)
        flow.metadata['oneboard_allowed'] = allowed
        flow.metadata['oneboard_record'] = allowed and (not self.paused or flow.metadata.get('oneboard_replay', False))
        self.header_rules(flow, 'request')
        length = flow.request.headers.get('content-length', '')
        if (length.isdigit() and int(length) > 1024 * 1024) or 'transfer-encoding' in flow.request.headers:
            self.stream(flow, 'request')
        else: flow.request.stream = False

    def stream(self, flow, direction):
        message = getattr(flow, direction)
        key = 'oneboard_' + direction
        flow.metadata[key] = bytearray()
        flow.metadata[key + '_bytes'] = 0
        def receive(data):
            flow.metadata[key + '_bytes'] += len(data)
            saved = flow.metadata[key]
            saved.extend(data[:max(0, BODY_LIMIT - len(saved))])
            if direction == 'response' and time.monotonic() - flow.metadata.get('oneboard_last_emit', 0) >= 0.5:
                self.publish(flow, completed=False)
            return data
        # Stream large and unknown responses while forwarding all bytes unchanged.
        message.stream = receive

    async def request(self, flow):
        if 'oneboard_record' not in flow.metadata:
            flow.metadata['oneboard_record'] = not self.paused or flow.metadata.get('oneboard_replay', False)
        self.publish(flow, completed=False)
        await self.apply_rules(flow, 'request')

    def responseheaders(self, flow):
        self.header_rules(flow, 'response')
        # Response rewrite/mock require buffering, bounded by mitmproxy body_size_limit.
        matching = any(r.get('enabled') and r.get('stage') == 'response' and
                       fnmatch.fnmatchcase(flow.request.pretty_url, r.get('pattern', '')) and
                       r.get('kind') in ('rewrite', 'breakpoint', 'delay', 'block') for r in self.rules)
        length = flow.response.headers.get('content-length', '')
        can_buffer = length.isdigit() and int(length) <= 1024 * 1024
        if not matching or not can_buffer: self.stream(flow, 'response')
        self.publish(flow, completed=False)

    async def response(self, flow):
        await self.apply_rules(flow, 'response')
        self.publish(flow)

    def error(self, flow): self.publish(flow)

    def websocket_message(self, flow):
        if not flow.metadata.get('oneboard_record', False): return
        message = flow.websocket.messages[-1]
        emit('stream', id=flow.id, direction='发送' if message.from_client else '接收',
             content=base64.b64encode(message.content[:16384]).decode(), size=len(message.content))
        # The adapter owns bounded previews; mitmproxy needn't retain the entire conversation.
        if len(flow.websocket.messages) > 100: del flow.websocket.messages[:-100]

    def tcp_message(self, flow): self.transport(flow, 'TCP')
    def udp_message(self, flow): self.transport(flow, 'UDP')
    def transport(self, flow, protocol):
        if self.paused or not flow.messages: return
        message = flow.messages[-1]
        host, port = flow.server_conn.address or ('unknown', 0)
        raw = message.content[:BODY_LIMIT]
        emit('flow', flow=dict(id=flow.id, sessionID='', method=protocol,
            url=protocol.lower() + '://' + host + ':' + str(port), status=0, duration=0,
            timestamp=message.timestamp, requestHeaders=[], responseHeaders=[],
            requestBody=base64.b64encode(raw if message.from_client else b'').decode(),
            responseBody=base64.b64encode(raw if not message.from_client else b'').decode(),
            requestBytes=len(message.content) if message.from_client else 0,
            responseBytes=len(message.content) if not message.from_client else 0,
            truncated=len(message.content)>BODY_LIMIT, error='', protocol=protocol, completed=False,
            favorite=False, replayOf=None))
        emit('stream', id=flow.id, direction='发送' if message.from_client else '接收',
             content=base64.b64encode(raw[:16384]).decode(), size=len(message.content))
        if len(flow.messages) > 100: del flow.messages[:-100]

    def dns_response(self, flow):
        if self.paused: return
        request, response = flow.request, flow.response
        host = str(request.questions[0].name) if request.questions else 'unknown'
        req = str(request).encode(); res = str(response).encode()
        emit('flow', flow=dict(id=flow.id, sessionID='', method='DNS', url='dns://' + host,
             status=0, duration=0, timestamp=time.time(), requestHeaders=[], responseHeaders=[],
             requestBody=base64.b64encode(req[:BODY_LIMIT]).decode(), responseBody=base64.b64encode(res[:BODY_LIMIT]).decode(),
             requestBytes=len(req), responseBytes=len(res), truncated=len(req)>BODY_LIMIT or len(res)>BODY_LIMIT,
             error='', protocol='DNS', completed=True, favorite=False, replayOf=None))

    async def apply_rules(self, flow, stage):
        if not flow.metadata.get('oneboard_allowed', True): return
        for rule in self.rules:
            if not rule.get('enabled') or rule.get('stage', 'request') != stage: continue
            if not fnmatch.fnmatchcase(flow.request.pretty_url, rule.get('pattern', '')): continue
            kind = rule.get('kind')
            if kind == 'rewrite' and (rule.get('target') or 'body') != 'body': continue
            target = flow.request if stage == 'request' else flow.response
            if target and target.stream and kind in ('rewrite', 'breakpoint', 'block'):
                emit('error', message='流式或大正文已经转发，未应用 ' + kind + ' 规则')
                continue
            emit('ruleHit', id=flow.id, rule=rule.get('id', ''), kind=kind)
            if kind == 'block':
                flow.response = http.Response.make(403, b'Blocked by OneBoard')
                return
            if kind == 'mock' and stage == 'request':
                flow.response = http.Response.make(int(rule.get('status', 200)), rule.get('value', '').encode(), {'Content-Type': 'application/json'})
                return
            if kind == 'rewrite':
                target = flow.request if stage == 'request' else flow.response
                if target:
                    target.text = rule.get('value', '')
                    flow.metadata.pop('oneboard_' + stage, None)
            if kind == 'delay': await asyncio.sleep(min(max(float(rule.get('delay', 0)), 0), 30))
            if kind == 'breakpoint' and len(self.pending) < 20:
                self.pending[flow.id] = flow
                flow.intercept()
                emit('breakpoint', id=flow.id, url=flow.request.pretty_url, stage=stage)
                try: await asyncio.wait_for(flow.wait_for_resume(), min(max(float(rule.get('delay', 30)), 1), 60))
                except asyncio.TimeoutError: flow.resume()
                self.pending.pop(flow.id, None)
                emit('resolved', id=flow.id)

    def publish(self, flow, completed=True):
        if not flow.metadata.get('oneboard_record', False): return
        flow.metadata['oneboard_last_emit'] = time.monotonic()
        request, response = flow.request, flow.response
        if request is None: return
        def body(direction):
            message = getattr(flow, direction)
            if message is None: return '', 0, False
            raw = message.raw_content
            if raw is None: raw = bytes(flow.metadata.get('oneboard_' + direction, b''))
            size = max(len(raw), flow.metadata.get('oneboard_' + direction + '_bytes', 0))
            return base64.b64encode(raw[:BODY_LIMIT]).decode(), size, size > BODY_LIMIT
        def decoded(raw, message):
            if not message: return None
            encoding = message.headers.get('content-encoding', '').lower()
            if encoding not in ('gzip', 'deflate'): return None
            try:
                decoder = zlib.decompressobj(31 if encoding == 'gzip' else 15)
                value = decoder.decompress(base64.b64decode(raw), BODY_LIMIT)
                return base64.b64encode(value).decode()
            except zlib.error: return None
        req, req_size, req_cut = body('request')
        res, res_size, res_cut = body('response')
        stamp = request.timestamp_start or time.time()
        end = (response.timestamp_end if response else None) or time.time()
        timings = {}
        def timing(name, start, finish):
            if start is not None and finish is not None and finish >= start:
                timings[name] = round((finish - start) * 1000, 2)
        server = flow.server_conn
        timing('TCP 连接', server.timestamp_start, server.timestamp_tcp_setup)
        timing('TLS 握手', server.timestamp_tcp_setup, server.timestamp_tls_setup)
        timing('发送请求', request.timestamp_start, request.timestamp_end)
        if response:
            timing('等待响应', request.timestamp_end, response.timestamp_start)
            timing('接收响应', response.timestamp_start, response.timestamp_end)
        emit('flow', flow=dict(id=flow.id, sessionID='', method=request.method, url=request.pretty_url,
            timings=timings, status=response.status_code if response else 0, duration=max(0, (end - stamp)*1000),
            timestamp=stamp, requestHeaders=headers(request.headers), responseHeaders=headers(response.headers) if response else [],
            requestBody=req, responseBody=res, requestDecoded=decoded(req, request), responseDecoded=decoded(res, response), requestTruncated=req_cut, responseTruncated=res_cut, requestBytes=req_size, responseBytes=res_size,
            truncated=req_cut or res_cut, error=flow.error.msg if flow.error else '',
            protocol=request.http_version, completed=completed, replayToken=flow.metadata.get('oneboard_replay_token'), replayOf=flow.metadata.get('oneboard_source'), favorite=False))

    def done(self):
        for task in self.tasks: task.cancel()
        for flow in self.pending.values(): flow.resume()

addons = [Capture()]
