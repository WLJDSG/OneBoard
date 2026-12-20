import { DurableObject } from "cloudflare:workers";
import { budget } from "./policy.mjs";
import { ensure, failure, json } from "./protocol.mjs";
import { CloudflareTurn } from "./turn.mjs";
import { PersonalService } from "./service.mjs";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/v1/health") return json({ version: 1 });
    // The client never chooses the account ledger. Keep the same object ID across upgrades.
    try {
      const ledger = env.ACCOUNT_LEDGER;
      return await ledger.get(ledger.idFromName("oneboard-remote-account-v1")).fetch(request);
    } catch {
      return json({ error: "SERVICE_UNAVAILABLE" }, 503);
    }
  }
};

export class RemoteAccount extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    const db = {
      query: (sql, ...args) => ctx.storage.sql.exec(sql, ...args).toArray(),
      one: (sql, ...args) => ctx.storage.sql.exec(sql, ...args).toArray()[0],
      atomic: action => ctx.storage.transactionSync(action)
    };
    this.service = new PersonalService(db, env, budget, new CloudflareTurn(env));
  }

  async schedule(delay) {
    if (delay === null) return;
    const next = Date.now() + delay;
    const alarm = await this.ctx.storage.getAlarm();
    if (!alarm || alarm > next) await this.ctx.storage.setAlarm(next);
  }

  async fetch(request) {
    try {
      // A persisted alarm also covers termination in the middle of a provider call.
      await this.schedule(10_000);
      const response = await this.service.dispatch(request, hash => this.upgrade(hash));
      this.liveSockets();
      this.ctx.waitUntil(this.service.relay.revokePending());
      return response;
    } catch (error) {
      return failure(error);
    }
  }

  liveSockets() {
    const active = new Map();
    for (const ws of this.ctx.getWebSockets()) {
      try {
        const device = this.service.account.authenticate(ws.deserializeAttachment()).device;
        active.set(device, ws);
      } catch {
        ws.close(1008, "AUTH_REQUIRED");
      }
    }
    return active;
  }

  upgrade(hash) {
    const device = this.service.account.authenticate(hash).device;
    const active = this.liveSockets();
    ensure(!active.has(device), 409, "SOCKET_EXISTS");
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
    // Store only the ticket digest so hibernation never persists an access token.
    server.serializeAttachment(hash);
    for (const row of this.service.backlog(hash)) server.send(row.frame);
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, message) {
    try {
      const packet = this.service.signal(ws.deserializeAttachment(), message);
      if (packet) this.liveSockets().get(packet.targetID)?.send(packet.frame);
      await this.schedule(30_000);
    } catch {
      ws.close(1008, "SIGNAL_REJECTED");
    }
  }

  webSocketClose(ws) {
    ws.close(1000);
  }

  webSocketError(ws) {
    ws.close(1011);
  }

  async alarm() {
    const delay = this.service.maintenance();
    this.liveSockets();
    await this.schedule(delay);
    await this.service.relay.revokePending();
  }
}
