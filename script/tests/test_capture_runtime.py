"""Real mitmdump tests on loopback fixtures only. No system proxy or trust changes."""
import base64
import gzip
import hashlib
import http.server
import json
import os
import pathlib
import platform
import queue
import socket
import socketserver
import ssl
import subprocess
import tempfile
import threading
import time

ROOT=pathlib.Path(__file__).resolve().parents[2]
ENGINE=ROOT/('.build-work/capture-runtime/runtime-'+platform.machine()+'/mitmproxy.app/Contents/MacOS/mitmdump')
ADDON=ROOT/'Plugins/com.oneboard.plugin.network-capture/Runtime/oneboard_capture.py'
# Exercise the real command constructor in the bundled Python runtime without
# resolving these fixture destinations or opening an upstream connection.
with tempfile.TemporaryDirectory(prefix='capture-replay-headers-') as folder:
    probe=pathlib.Path(folder)/'probe.py'
    probe.write_text("""
import runpy
from mitmproxy import ctx
namespace = runpy.run_path(ADDON_PATH)
def running():
    original = ctx.master.commands.call
    requests = []
    ctx.master.commands.call = lambda command, flows: requests.extend(f.request for f in flows)
    try:
        capture = namespace['Capture']()
        cases = [
            ('http://example.test/path', 'example.test'),
            ('https://example.test:443/path', 'example.test'),
            ('https://example.test:8443/path', 'example.test:8443'),
            ('http://[::1]/path', '[::1]'),
            ('https://[::1]:8443/path', '[::1]:8443'),
            ('https://xn--bcher-kva.example/path', 'xn--bcher-kva.example'),
        ]
        for address, expected in cases:
            capture.command({'action':'replay', 'flow':{'id':'fixture', 'method':'GET', 'url':address,
                'requestHeaders':[{'name':'Host','value':'stale.example'}, {'name':'HOST','value':'duplicate.example'}], 'requestBody':''}})
            request = requests[-1]
            assert request.headers.get_all('Host') == [expected], (address, request.headers.get_all('Host'))
        print('PASS replay Host construction: default ports, custom ports, IPv6, IDNA and duplicate removal', flush=True)
    finally:
        ctx.master.commands.call = original
        ctx.master.shutdown()
""".replace('ADDON_PATH',repr(str(ADDON))))
    result=subprocess.run([str(ENGINE),'-q','--set','server=false','--set','confdir='+folder,'-s',str(probe)],input='',capture_output=True,text=True,timeout=20)
    assert result.returncode==0 and 'PASS replay Host construction' in result.stdout, result.stdout+result.stderr
    print(result.stdout.strip())

# Certificate preparation must not open a proxy listener or require system trust.
with tempfile.TemporaryDirectory(prefix='capture-cert-only-') as folder, socket.socket() as reserved:
    reserved.bind(('127.0.0.1', 0)); reserved.listen()
    env = dict(os.environ, ONEBOARD_CERTIFICATE_ONLY='1')
    result = subprocess.run([str(ENGINE), '-q', '--listen-host', '127.0.0.1', '--listen-port', str(reserved.getsockname()[1]), '--set', 'server=false', '--set', 'confdir='+folder, '-s', str(ADDON)], env=env, input='', capture_output=True, text=True, timeout=20)
    assert result.returncode == 0, result.stderr
    assert (pathlib.Path(folder)/'mitmproxy-ca-cert.cer').exists()
    assert (pathlib.Path(folder)/'mitmproxy-ca.pem').exists()
    print('PASS first-run certificate preparation without listener or trust changes')
COUNTS={}
BIG=b'oneboard-capture-fixture\0' * (450000)
class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def parse_request(self):
        if not super().parse_request(): return False
        # Match nginx's HTTP/1.1 requirement instead of silently accepting
        # missing Host as BaseHTTPRequestHandler does by default.
        if self.request_version == 'HTTP/1.1' and len(self.headers.get_all('Host', [])) != 1:
            self.send_error(400, 'Bad Request: exactly one Host header is required')
            return False
        expected = getattr(self.server, 'expected_host', None)
        if expected is not None and self.headers.get('Host') != expected:
            self.send_error(400, 'Bad Request: incorrect Host destination')
            return False
        return True
    def do_GET(self):
        COUNTS[self.path]=COUNTS.get(self.path,0)+1
        body=BIG if self.path=='/big' else b'{"items":[{"name":"Keyboard"}],"token":"fixture-secret"}'
        if self.path=='/gzip': body=gzip.compress(body)
        if self.path=='/ws':
            accept=base64.b64encode(hashlib.sha1((self.headers['Sec-WebSocket-Key']+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
            self.send_response(101);self.send_header('Upgrade','websocket');self.send_header('Connection','Upgrade');self.send_header('Sec-WebSocket-Accept',accept);self.end_headers();self.wfile.flush()
            prefix=self.rfile.read(2);length=prefix[1]&127;mask=self.rfile.read(4);payload=self.rfile.read(length)
            decoded=bytes(b^mask[i%4] for i,b in enumerate(payload));self.wfile.write(bytes([0x81,len(decoded)])+decoded);self.wfile.flush();time.sleep(.5);self.close_connection=True;return
        if self.path=='/sse':
            self.send_response(200);self.send_header('Content-Type','text/event-stream');self.send_header('Connection','close');self.end_headers()
            for index in range(3):self.wfile.write(('data: '+str(index)+'\n\n').encode());self.wfile.flush();time.sleep(.6)
            self.close_connection=True;return
        self.send_response(200);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(body)));
        if self.path=='/gzip': self.send_header('Content-Encoding','gzip')
        self.send_header('X-Test','one');self.send_header('X-Test','two');self.end_headers();self.wfile.write(body)
    def do_POST(self):
        COUNTS[self.path]=COUNTS.get(self.path,0)+1
        body=self.rfile.read(int(self.headers['Content-Length']))
        self.send_response(200);self.send_header('Content-Type','application/octet-stream');self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body)
    def log_message(self,*args):pass
class Server(socketserver.ThreadingMixIn,http.server.HTTPServer):daemon_threads=True

def port():
    with socketserver.TCPServer(('127.0.0.1',0),Handler) as s:return s.server_address[1]
with tempfile.TemporaryDirectory(prefix='oneboard-capture-test-') as directory:
    directory=pathlib.Path(directory)
    cert=directory/'server.crt';key=directory/'server.key'
    subprocess.run(['/usr/bin/openssl','req','-x509','-newkey','rsa:2048','-nodes','-keyout',str(key),'-out',str(cert),'-days','1','-subj','/CN=localhost','-addext','subjectAltName=DNS:localhost,IP:127.0.0.1'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=True)
    server=Server(('127.0.0.1',0),Handler);threading.Thread(target=server.serve_forever,daemon=True).start()
    secure=Server(('127.0.0.1',0),Handler);ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);ctx.load_cert_chain(cert,key);secure.socket=ctx.wrap_socket(secure.socket,server_side=True);threading.Thread(target=secure.serve_forever,daemon=True).start()
    server.expected_host=f'127.0.0.1:{server.server_port}'
    secure.expected_host=f'localhost:{secure.server_port}'
    proxy=port();events=queue.Queue();seen=[]
    config=directory/'mitm';config.mkdir(mode=0o700)
    p=subprocess.Popen([str(ENGINE),'-q','--listen-host','127.0.0.1','--listen-port',str(proxy),'--set','confdir='+str(config),'--set','ssl_verify_upstream_trusted_ca='+str(cert),'-s',str(ADDON)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
    def read():
        for line in p.stdout:
            try: events.put(json.loads(line))
            except ValueError: pass
    threading.Thread(target=read,daemon=True).start()
    def wait(predicate,timeout=10):
        end=time.monotonic()+timeout
        while time.monotonic()<end:
            event=events.get(timeout=max(.01,end-time.monotonic()));seen.append(event)
            if predicate(event):return event
        raise AssertionError('event timeout')
    def command(value):p.stdin.write(json.dumps(value)+'\n');p.stdin.flush()
    def fetch(path,https=False,body=None):
        url=('https://localhost:'+str(secure.server_port) if https else 'http://127.0.0.1:'+str(server.server_port))+path
        args=['curl','--fail','--silent','--show-error','--noproxy','','--proxy','http://127.0.0.1:'+str(proxy),'--cacert',str(config/'mitmproxy-ca-cert.pem'),url]
        if body is not None: args+=['--data-binary','@-']
        return subprocess.run(args,input=body,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True).stdout
    def completed(path):return wait(lambda e:e.get('event')=='flow' and e['flow']['url'].endswith(path) and e['flow'].get('completed'))['flow']
    try:
        assert wait(lambda e:e.get('event')=='ready')['engine']=='12.2.3'
        assert b'Keyboard' in fetch('/products');flow=completed('/products')
        assert [x['value'] for x in flow['responseHeaders'] if x['name'].lower()=='x-test']==['one','two']
        print('PASS HTTP and duplicate headers')
        command({'action':'replay','flow':flow,'token':'test-replay'})
        replay=wait(lambda e:e.get('event')=='flow' and e['flow'].get('replayToken')=='test-replay' and e['flow'].get('completed'))['flow']
        assert replay['status']==200, f"Replay returned {replay['status']}; Host headers: {[h for h in replay['requestHeaders'] if h['name'].lower() == 'host']}"
        assert replay['replayOf']==flow['id'];assert COUNTS['/products']==2
        print('PASS real replay, exact upstream count and source linkage')
        assert b'Keyboard' in fetch('/tls',True);assert completed('/tls')['status']==200
        print('PASS HTTPS with isolated CA and upstream trust validation')
        # An edited destination must replace the captured Host, not reuse it.
        edited=dict(flow, url=f'https://localhost:{secure.server_port}/tls-replay')
        edited['requestHeaders']=flow['requestHeaders'] + [
            {'name':'hOsT','value':'stale.example:1234'},
            {'name':'X-Replay-Tag','value':'one'}, {'name':'X-Replay-Tag','value':'two'}]
        command({'action':'replay','flow':edited,'token':'tls-replay'})
        replay=wait(lambda e:e.get('event')=='flow' and e['flow'].get('replayToken')=='tls-replay' and e['flow'].get('completed'))['flow']
        assert replay['status']==200, replay['status']
        assert [h['value'] for h in replay['requestHeaders'] if h['name'].lower()=='host']==[secure.expected_host]
        assert [h['value'] for h in replay['requestHeaders'] if h['name'].lower()=='x-replay-tag']==['one','two']
        assert COUNTS['/tls-replay']==1
        print('PASS HTTPS replay replaces stale mixed-case Host, retains non-default port and duplicate end-to-end headers')
        payload=b'\x00\xffbinary\r\n';assert fetch('/binary',body=payload)==payload
        captured=completed('/binary');assert base64.b64decode(captured['requestBody'])==payload
        print('PASS binary POST forwarding and capture')
        command({'action':'replay','flow':captured,'token':'binary-replay'})
        replay=wait(lambda e:e.get('event')=='flow' and e['flow'].get('replayToken')=='binary-replay' and e['flow'].get('completed'))['flow']
        assert replay['status']==200
        assert base64.b64decode(replay['responseBody'])==payload
        assert COUNTS['/binary']==2
        print('PASS binary POST replay preserves payload and recomputes framing')
        body=fetch('/big');assert hashlib.sha256(body).digest()==hashlib.sha256(BIG).digest()
        captured=completed('/big');assert captured['truncated'];assert len(base64.b64decode(captured['responseBody']))==262144
        print('PASS 10 MB response fully forwarded, capture bounded to 256 KB')
        assert b'data: 2' in fetch('/sse');completed('/sse')
        assert any(e.get('event')=='flow' and e['flow']['url'].endswith('/sse') and not e['flow'].get('completed') and e['flow']['responseBody'] for e in seen)
        print('PASS SSE partial updates before completion')
        raw=fetch('/gzip');captured=completed('/gzip');assert base64.b64decode(captured['responseBody'])==raw
        assert b'Keyboard' in base64.b64decode(captured['responseDecoded'])
        print('PASS gzip preserves raw bytes and provides bounded decoded preview')
        with socket.create_connection(('127.0.0.1',proxy),timeout=5) as client:
            key=base64.b64encode(os.urandom(16)).decode()
            upgrade=f'GET http://127.0.0.1:{server.server_port}/ws HTTP/1.1\r\nHost: 127.0.0.1:{server.server_port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n'
            client.sendall(upgrade.encode());response=b''
            while b'\r\n\r\n' not in response:response+=client.recv(1)
            assert b'101' in response
            mask=os.urandom(4);payload=b'hello';client.sendall(bytes([0x81,0x80|len(payload)])+mask+bytes(b^mask[i%4] for i,b in enumerate(payload)))
            echo=client.recv(7)
            while len(echo)<7:echo+=client.recv(7-len(echo))
            assert echo[2:]==b'hello'
        stream=wait(lambda e:e.get('event')=='stream' and base64.b64decode(e.get('content',''))==b'hello')
        assert stream['direction'] in ('发送','接收')
        print('PASS WebSocket forwarding and message capture')
        command({'action':'rules','rules':[{'id':'mock','enabled':True,'stage':'request','kind':'mock','pattern':'*/mock','value':'{"mock":true}','status':201}]});wait(lambda e:e.get('event')=='rulesApplied')
        assert json.loads(fetch('/mock'))=={'mock':True};assert completed('/mock')['status']==201;assert '/mock' not in COUNTS
        print('PASS Mock avoids upstream entirely')
        command({'action':'rules','rules':[{'id':'break','enabled':True,'stage':'request','kind':'breakpoint','pattern':'*/break','delay':1}]});wait(lambda e:e.get('event')=='rulesApplied')
        started=time.monotonic();fetch('/break');completed('/break');assert time.monotonic()-started>=.9
        print('PASS breakpoint timeout releases request')
        command({'action':'rules','rules':[{'id':'rewrite','enabled':True,'stage':'response','kind':'rewrite','pattern':'*/rewrite','value':'{"changed":true}'}]});wait(lambda e:e.get('event')=='rulesApplied')
        assert json.loads(fetch('/rewrite'))=={'changed':True};completed('/rewrite')
        print('PASS bounded response rewrite')
    finally:
        p.stdin.close()
        try:p.wait(timeout=8)
        except subprocess.TimeoutExpired:p.terminate();p.wait(timeout=8)
        errors=p.stderr.read();server.shutdown();secure.shutdown()
        if errors:print(errors[-2000:])
        assert p.returncode==0,p.returncode
        print('PASS host EOF shuts down capture engine')

# Replaying stopped/imported sessions must work with no proxy listener or CA trust.
with tempfile.TemporaryDirectory(prefix='capture-replay-only-') as folder, socket.socket() as reserved:
    reserved.bind(('127.0.0.1', 0)); reserved.listen()
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    server.expected_host=f'127.0.0.1:{server.server_port}'
    threading.Thread(target=server.serve_forever, daemon=True).start()
    p = subprocess.Popen([str(ENGINE), '-q', '--listen-host', '127.0.0.1', '--listen-port', str(reserved.getsockname()[1]), '--set', 'server=false', '--set', 'confdir='+folder, '-s', str(ADDON)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    events = queue.Queue()
    def read_replay():
        for line in p.stdout:
            try: events.put(json.loads(line))
            except ValueError: pass
    threading.Thread(target=read_replay, daemon=True).start()
    try:
        deadline = time.monotonic() + 20
        while True:
            event = events.get(timeout=max(.01, deadline-time.monotonic()))
            if event.get('event') == 'ready': break
        draft = {'id':'standalone-source', 'url':f'http://127.0.0.1:{server.server_port}/standalone', 'method':'GET', 'requestHeaders':[], 'requestBody':''}
        p.stdin.write(json.dumps({'action':'replay','flow':draft,'token':'standalone-token'})+'\n'); p.stdin.flush()
        while True:
            event = events.get(timeout=max(.01, deadline-time.monotonic()))
            if event.get('event') == 'flow' and event['flow'].get('completed'):
                assert event['flow']['status'] == 200
                assert event['flow']['replayOf'] == 'standalone-source'
                assert event['flow']['replayToken'] == 'standalone-token'
                break
        assert COUNTS['/standalone'] == 1
        print('PASS standalone replay with proxy port occupied, no system proxy or trust changes')
    finally:
        p.stdin.close(); p.wait(timeout=8); server.shutdown()
        assert p.returncode == 0, p.stderr.read()
