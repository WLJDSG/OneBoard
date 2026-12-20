"""Local, single-use TURN test. No credentials in arguments, logs or persistent files."""
import json
import re
import secrets
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

def send(key_id, secret, username=None):
    url = "https://rtc.live.cloudflare.com/v1/turn/keys/" + key_id + "/credentials/"
    url += urllib.parse.quote(username, safe="") + "/revoke" if username else "generate-ice-servers"
    body = b"" if username else json.dumps({"ttl": 60, "customIdentifier": "oneboard-probe-" + secrets.token_hex(6)}).encode()
    req = urllib.request.Request(url, data=body, headers={"Authorization": "Bearer " + secret,
                                                        "Content-Type": "application/json"}, method="POST")
    with urllib.request.build_opener(NoRedirect).open(req, timeout=10) as response:
        if username:
            return response.status == 204
        data = json.loads(response.read(32768))
        entry = data["iceServers"]
        if isinstance(entry, list):
            entry = next(e for e in entry if e.get("credential"))
        urls = [u for u in entry["urls"] if re.fullmatch(r"turns?:turn\.cloudflare\.com:(3478|443|5349|80)(\?transport=(udp|tcp))?", u)]
        if not urls or not entry["username"] or not entry["credential"]:
            raise ValueError()
        return {"urls": urls, "username": entry["username"], "credential": entry["credential"]}

class Probe(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, data, mime="application/json"):
        self.send_response(status)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'")
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def valid(self):
        return self.headers.get("Host") == self.server.authority and self.path.startswith(self.server.route)

    def do_GET(self):
        if not self.valid():
            return self.reply(404, b"{}")
        file = self.path[len(self.server.route):]
        assets = {"": ("probe.html", "text/html"), "probe.js": ("probe.js", "application/javascript")}
        if file not in assets:
            return self.reply(404, b"{}")
        name, mime = assets[file]
        self.reply(200, Path(__file__).with_name(name).read_bytes(), mime)

    def do_POST(self):
        s = self.server
        if not self.valid() or self.headers.get("Origin") != "http://" + s.authority or self.headers.get("Content-Type") != "application/json":
            return self.reply(403, b"{}")
        if self.path == s.route + "end":
            s.done = True
            return self.reply(200, b"{}")
        if self.path != s.route + "start" or s.used:
            return self.reply(409, b"{}")
        try:
            size = int(self.headers["Content-Length"])
            if size < 1 or size > 2048:
                raise ValueError()
            incoming = json.loads(self.rfile.read(size))
            key_id, secret = incoming["id"].strip(), incoming["secret"].strip()
            if not re.fullmatch(r"[a-fA-F0-9-]{32,40}", key_id) or not re.fullmatch(r"[a-zA-Z0-9_\-./+=]{24,1024}", secret):
                raise ValueError()
            s.used = True
            results = []
            for _ in range(2):
                result = send(key_id, secret)
                s.to_revoke.append((key_id, secret, result["username"]))
                results.append(result)
            s.until = time.monotonic() + 45
            self.reply(200, json.dumps(results).encode())
        except urllib.error.HTTPError as err:
            s.done = True
            self.reply(502, json.dumps({"code": err.code}).encode())
        except Exception:
            s.done = s.used
            self.reply(400, b"{}")

class Server(HTTPServer):
    def handle_error(self, request, client_address):
        pass

    def get_request(self):
        conn, addr = super().get_request()
        conn.settimeout(5)
        return conn, addr

def main():
    with Server(("127.0.0.1", 0), Probe) as s:
        s.authority = "127.0.0.1:" + str(s.server_port)
        s.route = "/" + secrets.token_urlsafe(24) + "/"
        s.timeout = 1
        s.until = time.monotonic() + 900
        s.done = s.used = False
        s.to_revoke = []
        print("http://" + s.authority + s.route, flush=True)
        try:
            while not s.done and time.monotonic() < s.until:
                s.handle_request()
        finally:
            for credentials in s.to_revoke:
                try:
                    ok = send(*credentials)
                except Exception:
                    ok = False
                print("Temporary credential revoked" if ok else "Revocation unconfirmed, TTL 60s", flush=True)

if __name__ == "__main__":
    main()
