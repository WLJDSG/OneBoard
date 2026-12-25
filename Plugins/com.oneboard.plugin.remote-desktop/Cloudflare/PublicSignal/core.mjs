export const DEVICE_ID_RE = /^[a-f0-9]{32}$/;
export const SESSION_ID_RE = /^[a-f0-9]{32}$/;
export const MSG_ID_RE = /^[a-zA-Z0-9_-]{16,64}$/;
export const B64URL_RE = /^[A-Za-z0-9_-]+$/;
export const BEARER_RE = /^Bearer ([A-Za-z0-9_-]{43})$/;
export const KINDS = new Set(["invite", "offer", "answer", "candidate", "cancel", "ack"]);
export const MAX_BODY_BYTES = 8_192;
export const MAX_FRAME_BYTES = 65_536;
export const MAX_INBOX_ITEMS = 128;
export const MAX_INBOX_BYTES = 1_048_576;
export const CHALLENGE_TTL_MS = 30_000;
export const TICKET_TTL_MS = 300_000;
export const SIGNAL_TTL_MS = 90_000;
export const RATE_WINDOW_MS = 60_000;
export const TURN_TTL_MS = 600_000;
export const TURN_RATE_WINDOW_MS = 600_000;

export class ServiceError extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
  }
}

export function ensure(ok, status = 400, code = "INVALID_REQUEST") {
  if (!ok) throw new ServiceError(status, code);
}

export function json(body, status = 200) {
  return Response.json(body, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff"
    }
  });
}

export function failure(error) {
  return error instanceof ServiceError
    ? json({ error: error.message }, error.status)
    : json({ error: "SERVICE_UNAVAILABLE" }, 503);
}

const enc = new TextEncoder();
const dec = new TextDecoder("utf-8", { fatal: true });

export function encodeBase64URL(bytes) {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replace(/=+$/, "");
}

export function decodeBase64URL(value, exactLength) {
  ensure(
    typeof value === "string" &&
      B64URL_RE.test(value) &&
      value.length === Math.ceil((exactLength * 4) / 3)
  );
  const raw = atob(value.replaceAll("-", "+").replaceAll("_", "/"));
  const bytes = Uint8Array.from(raw, ch => ch.charCodeAt(0));
  ensure(bytes.length === exactLength && encodeBase64URL(bytes) === value);
  return bytes;
}

export function toHex(bytes) {
  return Array.from(bytes, b => b.toString(16).padStart(2, "0")).join("");
}

export function randomToken() {
  return encodeBase64URL(crypto.getRandomValues(new Uint8Array(32)));
}

export async function sha256Bytes(bytes) {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
}

export async function sha256Base64URL(value) {
  return encodeBase64URL(await sha256Bytes(enc.encode(value)));
}

export async function deriveDeviceID(rawPublicKey) {
  const hash = await sha256Bytes(rawPublicKey);
  return toHex(hash.slice(0, 16));
}

async function verifyEd25519(publicKeyBytes, proofBytes, fields) {
  try {
    const key = await crypto.subtle.importKey("raw", publicKeyBytes, "Ed25519", false, ["verify"]);
    return await crypto.subtle.verify("Ed25519", key, proofBytes, enc.encode(fields.join("\n")));
  } catch {
    return false;
  }
}

export function parseObject(text) {
  let obj;
  try {
    obj = JSON.parse(text);
  } catch {
    throw new ServiceError(400, "INVALID_JSON");
  }
  ensure(obj && typeof obj === "object" && !Array.isArray(obj));
  return obj;
}

export async function readBoundedObject(request, limit = MAX_BODY_BYTES) {
  ensure(request.body, 400, "INVALID_BODY");
  const cl = request.headers.get("content-length");
  if (cl !== null) {
    ensure(Number(cl) <= limit, 413, "INVALID_SIZE");
  }
  const reader = request.body.getReader();
  let total = 0;
  const chunks = [];
  try {
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      total += value.byteLength;
      ensure(total <= limit, 413, "INVALID_SIZE");
      chunks.push(value);
    }
    const merged = new Uint8Array(total);
    let offset = 0;
    for (const c of chunks) {
      merged.set(c, offset);
      offset += c.byteLength;
    }
    return parseObject(dec.decode(merged));
  } catch (error) {
    await reader.cancel().catch(() => {});
    throw error instanceof ServiceError ? error : new ServiceError(400, "INVALID_BODY");
  }
}

export async function issueTurnCredentials(deviceID, env, now = Date.now()) {
  const host = typeof env?.TURN_HOST === "string" ? env.TURN_HOST.trim() : "";
  const secret = typeof env?.TURN_SECRET === "string" ? env.TURN_SECRET.trim() : "";
  if (!host || secret.length < 16) {
    throw new ServiceError(503, "RELAY_UNAVAILABLE");
  }
  if (typeof env?.TURN_ALLOWED_DEVICES === "string" && env.TURN_ALLOWED_DEVICES.trim()) {
    const allowed = env.TURN_ALLOWED_DEVICES.split(",").map(s => s.trim()).filter(Boolean);
    ensure(allowed.includes(deviceID), 403, "RELAY_FORBIDDEN");
  }
  const rawPort = Number(env?.TURN_PORT ?? 3478);
  const port = Number.isInteger(rawPort) && rawPort >= 1 && rawPort <= 65535 ? rawPort : 3478;
  const expiresAt = now + TURN_TTL_MS;
  const username = `${Math.floor(expiresAt / 1000)}:${deviceID.slice(0, 12)}`;
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(secret),
    { name: "HMAC", hash: "SHA-1" },
    false,
    ["sign"]
  );
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, enc.encode(username)));
  const credential = btoa(String.fromCharCode(...sig));
  return {
    urls: [`turn:${host}:${port}?transport=udp`, `turn:${host}:${port}?transport=tcp`],
    username,
    credential,
    expiresAt
  };
}

export function parseProxyHosts(raw) {
  if (typeof raw !== "string") return [];
  return raw
    .split(",")
    .map(item => item.trim().toLowerCase())
    .filter(Boolean);
}

export async function routePublicRequest(request, env) {
  try {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/v1/health") {
      const hasTurn = typeof env?.TURN_HOST === "string" && env.TURN_HOST.trim().length > 0 &&
        typeof env?.TURN_SECRET === "string" && env.TURN_SECRET.trim().length >= 16;
      return json({ version: 1, mode: "public-signal", relay: hasTurn ? "fallback-turn" : "disabled" });
    }
    if (request.method === "GET" && url.pathname === "/v1/endpoints") {
      const signed = typeof env?.SIGNED_ENDPOINTS_JSON === "string" ? env.SIGNED_ENDPOINTS_JSON.trim() : "";
      ensure(signed.length > 0 && enc.encode(signed).byteLength <= MAX_BODY_BYTES, 404, "ENDPOINTS_NOT_CONFIGURED");
      return new Response(signed, {
        status: 200,
        headers: {
          "Content-Type": "application/json",
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff"
        }
      });
    }
    ensure(url.protocol === "https:" && !url.search && !request.headers.has("Origin"), 403, "NATIVE_CLIENT_REQUIRED");

    const headerDevice = request.headers.get("X-OneBoard-Device");
    if (url.pathname === "/v1/challenges" || url.pathname === "/v1/sessions") {
      ensure(request.method === "POST", 405, "METHOD_NOT_ALLOWED");
      const body = await readBoundedObject(request);
      const deviceID = body.deviceID;
      ensure(typeof deviceID === "string" && DEVICE_ID_RE.test(deviceID), 400, "INVALID_DEVICE");
      if (headerDevice !== null) {
        ensure(headerDevice === deviceID, 400, "DEVICE_MISMATCH");
      }
      const stub = env.SIGNAL_HUB.get(env.SIGNAL_HUB.idFromName(deviceID));
      const proxyHosts = parseProxyHosts(env?.PROXY_HOST);
      const requestedProxy = (request.headers.get("X-OneBoard-Proxy-Host") || "").trim().toLowerCase();
      const forwardHeaders = {
        "Content-Type": "application/json",
        "X-OneBoard-Device": deviceID,
        "CF-Connecting-IP": request.headers.get("CF-Connecting-IP") ?? "local"
      };
      if (requestedProxy && proxyHosts.includes(requestedProxy)) {
        forwardHeaders["X-OneBoard-Signed-Host"] = requestedProxy;
      }
      const forward = new Request(url.toString(), {
        method: "POST",
        headers: forwardHeaders,
        body: JSON.stringify(body)
      });
      return await stub.fetch(forward);
    }

    if (url.pathname === "/v1/turn-credentials") {
      ensure(request.method === "POST", 405, "METHOD_NOT_ALLOWED");
      ensure(typeof headerDevice === "string" && DEVICE_ID_RE.test(headerDevice), 400, "INVALID_DEVICE");
      ensure(BEARER_RE.test(request.headers.get("Authorization") || ""), 401, "AUTH_REQUIRED");
      const stub = env.SIGNAL_HUB.get(env.SIGNAL_HUB.idFromName(headerDevice));
      return await stub.fetch(request);
    }

    if (url.pathname === "/v1/signals" && request.method === "GET" &&
        request.headers.get("Upgrade")?.toLowerCase() === "websocket") {
      ensure(typeof headerDevice === "string" && DEVICE_ID_RE.test(headerDevice), 400, "INVALID_DEVICE");
      ensure(BEARER_RE.test(request.headers.get("Authorization") || ""), 401, "AUTH_REQUIRED");
      const stub = env.SIGNAL_HUB.get(env.SIGNAL_HUB.idFromName(headerDevice));
      return await stub.fetch(request);
    }

    throw new ServiceError(404, "UNKNOWN_OPERATION");
  } catch (error) {
    return failure(error);
  }
}

const SCHEMA = [
  "CREATE TABLE IF NOT EXISTS meta (singleton INTEGER PRIMARY KEY CHECK(singleton=1), device TEXT NOT NULL)",
  "CREATE TABLE IF NOT EXISTS challenges (nonce TEXT PRIMARY KEY, expires INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS tickets (hash TEXT PRIMARY KEY, expires INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS rates (bucket TEXT PRIMARY KEY, count INTEGER NOT NULL, expires INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS inbox (sender TEXT NOT NULL, session TEXT NOT NULL, message TEXT NOT NULL, kind TEXT NOT NULL, frame TEXT NOT NULL, expires INTEGER NOT NULL, PRIMARY KEY(sender, message))"
];

export class SignalHubCore {
  constructor(db, deliverToPeer, clock = Date.now) {
    this.db = db;
    this.deliverToPeer = deliverToPeer;
    this.now = clock;
    this.db.atomic(() => {
      for (const sql of SCHEMA) this.db.query(sql);
    });
  }

  bindDevice(deviceID) {
    ensure(DEVICE_ID_RE.test(deviceID), 400, "INVALID_DEVICE");
    const row = this.db.one("SELECT device FROM meta WHERE singleton=1");
    if (!row) {
      this.db.query("INSERT INTO meta(singleton, device) VALUES(1, ?)", deviceID);
    } else {
      ensure(row.device === deviceID, 409, "DEVICE_MISMATCH");
    }
    return deviceID;
  }

  get deviceID() {
    return this.db.one("SELECT device FROM meta WHERE singleton=1")?.device ?? null;
  }

  limit(bucket, max, windowMs = RATE_WINDOW_MS) {
    const now = this.now();
    this.db.query("DELETE FROM rates WHERE bucket=? AND expires<=?", bucket, now);
    const existing = this.db.one("SELECT count FROM rates WHERE bucket=?", bucket);
    if (!existing) {
      ensure(this.db.one("SELECT count(*) AS n FROM rates").n < 256, 429, "RATE_LIMITED");
      this.db.query("INSERT INTO rates VALUES(?, 1, ?)", bucket, now + windowMs);
    } else {
      ensure(existing.count < max, 429, "RATE_LIMITED");
      this.db.query("UPDATE rates SET count=count+1 WHERE bucket=?", bucket);
    }
  }

  authorizeTurn(ticketHash, sourceKey) {
    const deviceID = this.authenticate(ticketHash);
    this.limit("turn-source:" + sourceKey, 12, TURN_RATE_WINDOW_MS);
    this.limit("turn", 6, TURN_RATE_WINDOW_MS);
    return deviceID;
  }

  challenge(deviceID, sourceKey) {
    this.bindDevice(deviceID);
    this.limit("source:" + sourceKey, 24);
    this.limit("challenge", 12);
    const nonce = randomToken();
    const expiresAt = this.now() + CHALLENGE_TTL_MS;
    this.db.query("DELETE FROM challenges WHERE expires<=?", this.now());
    this.db.query("INSERT INTO challenges VALUES(?, ?)", nonce, expiresAt);
    return { nonce, expiresAt };
  }

  async session(hostname, body, sourceKey) {
    const { deviceID, nonce, publicKey, proof } = body;
    ensure(typeof deviceID === "string" && DEVICE_ID_RE.test(deviceID), 400, "INVALID_DEVICE");
    ensure(typeof nonce === "string" && nonce.length === 43 && B64URL_RE.test(nonce), 401, "AUTH_REQUIRED");
    this.bindDevice(deviceID);
    this.limit("source:" + sourceKey, 24);
    const pubBytes = decodeBase64URL(publicKey, 32);
    const proofBytes = decodeBase64URL(proof, 64);
    const derived = await deriveDeviceID(pubBytes);
    ensure(derived === deviceID, 401, "AUTH_REQUIRED");

    const row = this.db.one(
      "DELETE FROM challenges WHERE nonce=? AND expires>? RETURNING nonce",
      nonce,
      this.now()
    );
    ensure(row, 401, "AUTH_REQUIRED");

    const ok = await verifyEd25519(pubBytes, proofBytes, [
      "oneboard-v1",
      "POST",
      "/v1/sessions",
      hostname,
      deviceID,
      nonce
    ]);
    ensure(ok, 401, "AUTH_REQUIRED");

    const value = randomToken();
    const hash = await sha256Base64URL(value);
    const expiresAt = this.now() + TICKET_TTL_MS;
    this.db.atomic(() => {
      this.db.query("DELETE FROM tickets");
      this.db.query("INSERT INTO tickets VALUES(?, ?)", hash, expiresAt);
    });
    return { token: value, expiresAt };
  }

  authenticate(ticketHash) {
    ensure(typeof ticketHash === "string" && ticketHash.length === 43 && B64URL_RE.test(ticketHash), 401, "AUTH_REQUIRED");
    const row = this.db.one("SELECT expires FROM tickets WHERE hash=? AND expires>?", ticketHash, this.now());
    ensure(row, 401, "AUTH_REQUIRED");
    return this.deviceID;
  }

  backlog(ticketHash) {
    this.authenticate(ticketHash);
    return this.db.query("SELECT frame FROM inbox WHERE expires>? ORDER BY rowid", this.now());
  }

  async handleSignal(ticketHash, raw) {
    const senderID = this.authenticate(ticketHash);
    this.limit("signals", 180);
    ensure(typeof raw === "string" && raw.length <= MAX_FRAME_BYTES && enc.encode(raw).byteLength <= MAX_FRAME_BYTES);
    const { targetID, sessionID, messageID, kind, ciphertext } = parseObject(raw);
    ensure(
      typeof targetID === "string" && DEVICE_ID_RE.test(targetID) && targetID !== senderID &&
      typeof sessionID === "string" && SESSION_ID_RE.test(sessionID) &&
      typeof messageID === "string" && MSG_ID_RE.test(messageID) &&
      KINDS.has(kind)
    );

    if (kind === "ack") {
      this.db.query(
        "DELETE FROM inbox WHERE sender=? AND session=? AND message=?",
        targetID,
        sessionID,
        messageID
      );
      return null;
    }

    if (kind === "invite") {
      this.limit("invites", 12);
    }
    ensure(typeof ciphertext === "string" && ciphertext.length >= 32 && B64URL_RE.test(ciphertext));
    const frame = JSON.stringify({ targetID, sessionID, messageID, kind, ciphertext, senderID });
    ensure(frame.length <= MAX_FRAME_BYTES, 413, "INVALID_SIZE");
    await this.deliverToPeer(targetID, { senderID, sessionID, messageID, kind, frame });
    return { targetID, messageID, kind };
  }

  deliver({ senderID, sessionID, messageID, kind, frame }) {
    ensure(
      typeof senderID === "string" && DEVICE_ID_RE.test(senderID) &&
      typeof sessionID === "string" && SESSION_ID_RE.test(sessionID) &&
      typeof messageID === "string" && MSG_ID_RE.test(messageID) &&
      KINDS.has(kind) && kind !== "ack" &&
      typeof frame === "string" && frame.length <= MAX_FRAME_BYTES
    );
    const now = this.now();
    this.db.query("DELETE FROM inbox WHERE expires<=?", now);
    const prior = this.db.one("SELECT frame FROM inbox WHERE sender=? AND message=?", senderID, messageID);
    if (prior) {
      ensure(prior.frame === frame, 409, "MESSAGE_CONFLICT");
      return { duplicate: true, frame: null };
    }
    if (kind === "invite") {
      const pending = this.db.one(
        "SELECT 1 FROM inbox WHERE sender=? AND session=? AND kind='invite' AND expires>?",
        senderID,
        sessionID,
        now
      );
      ensure(!pending, 409, "INVITE_PENDING");
    }
    const queued = this.db.one("SELECT count(*) AS n, coalesce(sum(length(frame)), 0) AS bytes FROM inbox");
    ensure(queued.n < MAX_INBOX_ITEMS && queued.bytes + frame.length <= MAX_INBOX_BYTES, 429, "QUEUE_FULL");
    this.db.query(
      "INSERT INTO inbox VALUES(?, ?, ?, ?, ?, ?)",
      senderID,
      sessionID,
      messageID,
      kind,
      frame,
      now + SIGNAL_TTL_MS
    );
    return { duplicate: false, frame };
  }

  sweep() {
    const now = this.now();
    this.db.query("DELETE FROM rates WHERE expires<=?", now);
    this.db.query("DELETE FROM challenges WHERE expires<=?", now);
    this.db.query("DELETE FROM tickets WHERE expires<=?", now);
    this.db.query("DELETE FROM inbox WHERE expires<=?", now);
    const next = this.db.one(
      "SELECT min(expires) AS expiry FROM (" +
      "SELECT min(expires) AS expires FROM rates " +
      "UNION ALL SELECT min(expires) FROM challenges " +
      "UNION ALL SELECT min(expires) FROM tickets " +
      "UNION ALL SELECT min(expires) FROM inbox)"
    )?.expiry;
    return next ? Math.max(1_000, next - now) : null;
  }
}
