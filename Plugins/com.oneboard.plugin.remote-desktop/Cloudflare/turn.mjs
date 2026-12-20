import { ensure, readBody, ServiceError } from "./protocol.mjs";

// Only these published TURN destinations are accepted, irrespective of the client request.
// STUN is configured separately on the direct path.
const allowed = new Set([
  "turn:turn.cloudflare.com:3478?transport=udp",
  "turn:turn.cloudflare.com:3478?transport=tcp",
  "turn:turn.cloudflare.com:443?transport=udp",
  "turn:turn.cloudflare.com:80?transport=tcp",
  "turns:turn.cloudflare.com:5349?transport=tcp",
  "turns:turn.cloudflare.com:443?transport=tcp"
]);

export class CloudflareTurn {
  constructor(env, send = fetch) {
    this.env = env;
    this.send = send;
  }

  get ready() {
    return /^[a-zA-Z0-9_-]{16,128}$/.test(this.env.TURN_KEY_ID || "") &&
      typeof this.env.TURN_KEY_API_TOKEN === "string" && this.env.TURN_KEY_API_TOKEN.length >= 16;
  }

  async post(path, body) {
    ensure(this.ready, 503, "RELAY_DISABLED");
    const url = "https://rtc.live.cloudflare.com/v1/turn/keys/" + this.env.TURN_KEY_ID + "/credentials/" + path;
    try {
      return await this.send(url, {
        method: "POST", redirect: "error", signal: AbortSignal.timeout(4000),
        headers: { Authorization: "Bearer " + this.env.TURN_KEY_API_TOKEN, "Content-Type": "application/json" },
        body: body ? JSON.stringify(body) : undefined
      });
    } catch {
      throw new ServiceError(503, "TURN_UNREACHABLE");
    }
  }

  async issue(ttl, customIdentifier) {
    ensure(Number.isInteger(ttl) && ttl >= 60 && ttl <= 120);
    const response = await this.post("generate-ice-servers", { ttl, customIdentifier });
    if (!response.ok) {
      const reason = { 401: "AUTH_REQUIRED", 402: "PAYMENT_REQUIRED", 403: "SCOPE_MISSING", 429: "RATE_LIMITED" };
      throw new ServiceError(503, reason[response.status] || "TURN_UNREACHABLE");
    }
    const payload = await readBody(response, 16_384);
    const entry = Array.isArray(payload.iceServers) && payload.iceServers.find(s => s && s.credential);
    ensure(entry && typeof entry.username === "string" && entry.username.length > 0 && entry.username.length <= 512 &&
      entry.username !== "." && entry.username !== ".." &&
      typeof entry.credential === "string" && entry.credential.length > 0 && entry.credential.length <= 512 &&
      Array.isArray(entry.urls), 502, "BAD_TURN_RESPONSE");
    const urls = [...new Set(entry.urls.filter(url => allowed.has(url)))];
    ensure(urls.length, 502, "BAD_TURN_RESPONSE");
    return { username: entry.username, credential: entry.credential, urls };
  }

  async revoke(username) {
    ensure(typeof username === "string" && username.length > 0 && username !== "." && username !== "..");
    const result = await this.post(encodeURIComponent(username) + "/revoke");
    ensure(result.status === 204, 503, "TURN_REVOCATION_PENDING");
  }
}
