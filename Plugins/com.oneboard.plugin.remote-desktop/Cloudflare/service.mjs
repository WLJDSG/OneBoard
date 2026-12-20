import { Account } from "./account.mjs";
import { Relay } from "./relay.mjs";
import { digest, ensure, failure, id, json, parseObject, readBody, ServiceError, utf8 } from "./protocol.mjs";

const kinds = new Set(["invite", "offer", "answer", "candidate", "cancel", "ack"]);

export class PersonalService {
  constructor(db, env, budget, provider, clock) {
    this.db = db;
    this.account = new Account(db, env, clock);
    this.relay = new Relay(this.account, budget, provider);
  }

  async dispatch(request, upgrade) {
    try {
      const { hostname, search, pathname, protocol } = new URL(request.url);
      ensure(protocol === "https:" && !search && !request.headers.has("Origin"), 403, "NATIVE_CLIENT_REQUIRED");
      ensure(this.account.active, 403, "SERVICE_DISABLED");
      const now = this.account.now();
      const source = await digest(Math.floor(now / 60_000) + "/" + (request.headers.get("CF-Connecting-IP") ?? "local"));
      if (pathname === "/v1/challenges" || pathname === "/v1/sessions") {
        ensure(request.method === "POST");
        this.account.limit("anonymous", 120);
        this.account.limit("source:" + source, 24);
        const body = await readBody(request);
        return json(pathname === "/v1/challenges"
          ? this.account.challenge(body.deviceID)
          : await this.account.session(hostname, body));
      }

      const authorization = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(request.headers.get("Authorization") || "");
      ensure(authorization, 401, "AUTH_REQUIRED");
      const hash = await digest(authorization[1]);
      const user = this.account.authenticate(hash);
      this.account.limit("requests:" + user.device, 90);
      if (request.method === "GET" && pathname === "/v1/signals" &&
          request.headers.get("Upgrade")?.toLowerCase() === "websocket") {
        return upgrade(hash);
      }
      ensure(request.method === "POST" || request.method === "PUT", 404, "UNKNOWN_OPERATION");
      const body = await readBody(request);
      const { device, role } = this.account.authenticate(hash);
      const path = request.method + " " + pathname;
      const resource = /^(PUT|POST) \/v1\/devices\/([a-zA-Z0-9_-]{16,64})(\/revoke)?$/.exec(path);
      if (role === "owner") {
        if (resource && resource[1] === "PUT" && !resource[3]) return json(this.account.register(resource[2], body));
        if (resource && resource[1] === "POST" && resource[3]) {
          this.account.revoke(resource[2]);
          return json({ revoked: true });
        }
        if (path === "POST /v1/service/disable") {
          this.account.disable();
          return json({ disabled: true });
        }
        if (path === "PUT /v1/usage") return json(await this.relay.observe(body));
        if (path === "POST /v1/usage/unavailable") {
          this.relay.invalidate();
          return json({ suspended: true });
        }
      }
      if (resource || pathname.startsWith("/v1/usage") || pathname.startsWith("/v1/service/")) {
        throw new ServiceError(403, "OWNER_REQUIRED");
      }
      if (path === "POST /v1/relay/status") return json(this.relay.status(device, body));
      if (path === "POST /v1/relay/leases") return json(this.relay.reserve(device, body));
      const op = /^POST \/v1\/relay\/leases\/([a-zA-Z0-9_-]{43})\/(renew|credentials|release)$/.exec(path);
      ensure(op, 404, "UNKNOWN_OPERATION");
      if (op[2] === "renew") return json(this.relay.reserve(device, body, op[1]));
      if (op[2] === "credentials") return json(await this.relay.credentials(op[1], device, body.requestID, hash));
      this.relay.release(op[1], device);
      return json({ closed: true });
    } catch (error) {
      return failure(error);
    }
  }

  signal(ticketHash, raw) {
    const sender = this.account.authenticate(ticketHash);
    this.account.limit("signals:" + sender.device, 180);
    ensure(typeof raw === "string" && raw.length <= 65_536 && utf8(raw).byteLength <= 65_536);
    const { targetID, sessionID, messageID, kind, ciphertext } = parseObject(raw);
    ensure(id(targetID) && id(sessionID) && id(messageID) && kinds.has(kind));
    const target = this.account.device(targetID);
    if (sender.role === "viewer" || target.role === "owner") this.account.pair(targetID, sender.device);
    else this.account.pair(sender.device, targetID);

    if (kind === "ack") {
      this.db.query("DELETE FROM signals WHERE sender=? AND target=? AND message=? AND session=?",
        targetID, sender.device, messageID, sessionID);
      return null;
    }
    ensure(typeof ciphertext === "string" && /^[A-Za-z0-9_-]{32,}$/.test(ciphertext));
    const frame = JSON.stringify({ targetID, sessionID, messageID, kind, ciphertext, senderID: sender.device });
    ensure(frame.length <= 65_536, 413, "INVALID_SIZE");
    const now = this.account.now();
    const prior = this.db.one("SELECT frame FROM signals WHERE sender=? AND message=?", sender.device, messageID);
    if (prior) {
      ensure(prior.frame === frame, 409, "MESSAGE_CONFLICT");
      return null;
    }
    if (kind === "invite") {
      this.account.limit("invites:" + sender.device, 6);
      ensure(!this.db.one(
        "SELECT 1 FROM signals WHERE sender=? AND target=? AND kind='invite' AND expires>?", sender.device, targetID, now
      ), 409, "INVITE_PENDING");
    }
    const queued = this.db.one(
      "SELECT count(*) AS n, coalesce(sum(length(frame)),0) AS bytes FROM signals WHERE target=?", targetID
    );
    ensure(queued.n < 128 && queued.bytes + frame.length <= 1_048_576, 429, "QUEUE_FULL");
    this.db.query("INSERT INTO signals VALUES(?,?,?,?,?,?,?)",
      sender.device, targetID, sessionID, messageID, kind, frame, now + 90_000);
    return { targetID, frame };
  }

  backlog(hash) {
    const user = this.account.authenticate(hash);
    return this.db.query("SELECT frame FROM signals WHERE target=? AND expires>? ORDER BY rowid", user.device, this.account.now());
  }

  // No resident polling task. Account-alarm activity ends after the last temporary item.
  maintenance() {
    const now = this.account.now();
    this.account.sweep();
    if (this.db.one("SELECT 1 FROM leases WHERE closed=0 AND expires>? LIMIT 1", now)) {
      try { this.relay.check(); } catch { this.relay.pause(); }
      return 10_000;
    }
    if (this.db.one("SELECT 1 FROM credentials JOIN leases USING(lease) WHERE status='issued' AND expires>? LIMIT 1", now)) {
      return 10_000;
    }
    // No unbounded history after an inactive account stops publishing usage.
    // Retain unsettled budget rows until the old period ends or a fresh watermark arrives.
    const snapshot = this.db.one("SELECT ends FROM snapshot");
    if (snapshot && snapshot.ends <= now) {
      this.db.atomic(() => {
        this.db.query("DELETE FROM credentials WHERE lease IN (SELECT lease FROM leases WHERE expires<=?)", now - 600_000);
        this.db.query("DELETE FROM leases WHERE expires<=?", now - 600_000);
      });
    }
    const earliest = this.db.one(
      "SELECT min(expires) AS expiry FROM (SELECT min(expires) AS expires FROM challenges " +
      "UNION ALL SELECT min(expires) FROM tickets UNION ALL SELECT min(expires) FROM signals " +
      "UNION ALL SELECT min(expires) FROM rates)"
    ).expiry;
    if (earliest) return Math.max(1000, earliest - now);
    const lastLease = this.db.one("SELECT max(expires) AS expires FROM leases").expires;
    if (lastLease && snapshot) return Math.max(1000, Math.max(snapshot.ends, lastLease + 600_000) - now);
    return null;
  }
}
