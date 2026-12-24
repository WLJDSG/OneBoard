import { DurableObject } from "cloudflare:workers";
import {
  BEARER_RE,
  CHALLENGE_TTL_MS,
  DEVICE_ID_RE,
  MAX_FRAME_BYTES,
  RATE_WINDOW_MS,
  SIGNAL_TTL_MS,
  TICKET_TTL_MS,
  TURN_RATE_WINDOW_MS,
  ServiceError,
  SignalHubCore,
  ensure,
  failure,
  issueTurnCredentials,
  json,
  readBoundedObject,
  routePublicRequest,
  sha256Base64URL
} from "./core.mjs";

export default {
  fetch(request, env) {
    return routePublicRequest(request, env);
  }
};

export class SignalHub extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.env = env;
    const db = {
      query: (sql, ...args) => ctx.storage.sql.exec(sql, ...args).toArray(),
      one: (sql, ...args) => ctx.storage.sql.exec(sql, ...args).toArray()[0],
      atomic: fn => ctx.storage.transactionSync(fn)
    };
    this.core = new SignalHubCore(db, async (targetID, payload) => {
      const stub = env.SIGNAL_HUB.get(env.SIGNAL_HUB.idFromName(targetID));
      const resp = await stub.fetch(new Request("https://internal/deliver", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload)
      }));
      if (!resp.ok) {
        const data = await resp.json().catch(() => ({ error: "DELIVERY_FAILED" }));
        throw new ServiceError(resp.status, data.error || "DELIVERY_FAILED");
      }
    });
  }

  async schedule(delay) {
    if (delay === null) return;
    const next = Date.now() + delay;
    const current = await this.ctx.storage.getAlarm();
    if (!current || current > next) {
      await this.ctx.storage.setAlarm(next);
    }
  }

  liveSockets() {
    const live = [];
    for (const ws of this.ctx.getWebSockets()) {
      try {
        this.core.authenticate(ws.deserializeAttachment());
        live.push(ws);
      } catch {
        try { ws.close(1008, "AUTH_REQUIRED"); } catch {}
      }
    }
    return live;
  }

  async fetch(request) {
    try {
      const url = new URL(request.url);
      if (url.hostname === "internal" && url.pathname === "/deliver" && request.method === "POST") {
        const payload = await readBoundedObject(request, MAX_FRAME_BYTES + 1_024);
        const result = this.core.deliver(payload);
        if (!result.duplicate && result.frame) {
          for (const ws of this.liveSockets()) {
            try { ws.send(result.frame); } catch {}
          }
        }
        await this.schedule(SIGNAL_TTL_MS);
        return json({ ok: true, duplicate: result.duplicate });
      }

      const deviceID = request.headers.get("X-OneBoard-Device");
      ensure(typeof deviceID === "string" && DEVICE_ID_RE.test(deviceID), 400, "INVALID_DEVICE");
      const sourceKey = await sha256Base64URL(
        Math.floor(Date.now() / RATE_WINDOW_MS) + "/" + (request.headers.get("CF-Connecting-IP") ?? "local")
      );

      if (url.pathname === "/v1/challenges" && request.method === "POST") {
        await this.schedule(CHALLENGE_TTL_MS);
        return json(this.core.challenge(deviceID, sourceKey));
      }

      if (url.pathname === "/v1/sessions" && request.method === "POST") {
        const body = await readBoundedObject(request);
        const signedHost = request.headers.get("X-OneBoard-Signed-Host") || url.hostname;
        const ticket = await this.core.session(signedHost, body, sourceKey);
        await this.schedule(TICKET_TTL_MS);
        return json(ticket);
      }

      if (url.pathname === "/v1/turn-credentials" && request.method === "POST") {
        const auth = BEARER_RE.exec(request.headers.get("Authorization") || "");
        ensure(auth, 401, "AUTH_REQUIRED");
        const hash = await sha256Base64URL(auth[1]);
        const verifiedDevice = this.core.authorizeTurn(hash, sourceKey);
        const creds = await issueTurnCredentials(verifiedDevice, this.env);
        await this.schedule(TURN_RATE_WINDOW_MS);
        return json(creds);
      }

      if (url.pathname === "/v1/signals" && request.method === "GET" &&
          request.headers.get("Upgrade")?.toLowerCase() === "websocket") {
        const auth = BEARER_RE.exec(request.headers.get("Authorization") || "");
        ensure(auth, 401, "AUTH_REQUIRED");
        const hash = await sha256Base64URL(auth[1]);
        this.core.authenticate(hash);
        for (const ws of this.ctx.getWebSockets()) {
          try { ws.close(1000, "REPLACED"); } catch {}
        }
        const [client, server] = Object.values(new WebSocketPair());
        this.ctx.acceptWebSocket(server);
        server.serializeAttachment(hash);
        for (const row of this.core.backlog(hash)) {
          server.send(row.frame);
        }
        await this.schedule(SIGNAL_TTL_MS);
        return new Response(null, { status: 101, webSocket: client });
      }

      throw new ServiceError(404, "UNKNOWN_OPERATION");
    } catch (error) {
      return failure(error);
    }
  }

  async webSocketMessage(ws, message) {
    try {
      await this.core.handleSignal(ws.deserializeAttachment(), message);
      await this.schedule(SIGNAL_TTL_MS);
    } catch {
      try { ws.close(1008, "SIGNAL_REJECTED"); } catch {}
    }
  }

  webSocketClose(ws) {
    try { ws.close(1000); } catch {}
  }

  webSocketError(ws) {
    try { ws.close(1011); } catch {}
  }

  async alarm() {
    const delay = this.core.sweep();
    this.liveSockets();
    await this.schedule(delay);
  }
}
