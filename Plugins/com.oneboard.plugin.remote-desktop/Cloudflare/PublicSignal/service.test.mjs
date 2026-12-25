import assert from "node:assert/strict";
import { createHash, createHmac, generateKeyPairSync, sign } from "node:crypto";
import { DatabaseSync } from "node:sqlite";
import test from "node:test";

import { SignalHubCore, issueTurnCredentials, routePublicRequest } from "./core.mjs";

function makeDB() {
  const sqlite = new DatabaseSync(":memory:");
  return {
    query: (sql, ...args) => sqlite.prepare(sql).all(...args),
    one: (sql, ...args) => sqlite.prepare(sql).get(...args),
    atomic: fn => {
      sqlite.exec("BEGIN");
      try {
        const res = fn();
        sqlite.exec("COMMIT");
        return res;
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
    }
  };
}

function makeIdentity() {
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  const spki = publicKey.export({ format: "der", type: "spki" });
  const rawPub = spki.subarray(spki.length - 32);
  const deviceID = createHash("sha256").update(rawPub).digest("hex").slice(0, 32);
  const pubB64 = rawPub.toString("base64url");
  const signFields = fields => sign(null, Buffer.from(fields.join("\n"), "utf8"), privateKey).toString("base64url");
  return { deviceID, pubB64, signFields };
}

function b64urlSha256(str) {
  return createHash("sha256").update(str, "utf8").digest("base64url");
}

test("GET /v1/health reports public-signal and relay disabled", async () => {
  const resp = await routePublicRequest(new Request("https://oneboard-remote-signal.example.workers.dev/v1/health"), {});
  assert.equal(resp.status, 200);
  const body = await resp.json();
  assert.deepEqual(body, { version: 1, mode: "public-signal", relay: "disabled" });
});

test("self-proving Ed25519 challenge/session, multi-user isolation, backlog, ack, conflict and TTL sweep", async () => {
  let now = 1_700_000_000_000;
  const clock = () => now;
  const hubs = new Map();
  const getHub = deviceID => {
    if (!hubs.has(deviceID)) {
      hubs.set(deviceID, new SignalHubCore(makeDB(), async (targetID, payload) => {
        getHub(targetID).deliver(payload);
      }, clock));
    }
    return hubs.get(deviceID);
  };

  const host = "oneboard-remote-signal.example.workers.dev";
  const mac = makeIdentity();
  const phone = makeIdentity();
  const stranger = makeIdentity();
  const sessionID = "0123456789abcdef0123456789abcdef";
  const cipher = Buffer.alloc(48, 7).toString("base64url");

  // Mac login
  const chMac = getHub(mac.deviceID).challenge(mac.deviceID, "src1");
  const proofMac = mac.signFields(["oneboard-v1", "POST", "/v1/sessions", host, mac.deviceID, chMac.nonce]);
  const tkMac = await getHub(mac.deviceID).session(host, {
    deviceID: mac.deviceID,
    nonce: chMac.nonce,
    publicKey: mac.pubB64,
    proof: proofMac
  }, "src1");
  const hashMac = b64urlSha256(tkMac.token);

  // Replayed nonce must fail
  await assert.rejects(() => getHub(mac.deviceID).session(host, {
    deviceID: mac.deviceID,
    nonce: chMac.nonce,
    publicKey: mac.pubB64,
    proof: proofMac
  }, "src1"), /AUTH_REQUIRED/);

  // Mismatched deviceID / publicKey must fail
  const chBad = getHub(phone.deviceID).challenge(phone.deviceID, "src2");
  await assert.rejects(() => getHub(phone.deviceID).session(host, {
    deviceID: phone.deviceID,
    nonce: chBad.nonce,
    publicKey: stranger.pubB64,
    proof: stranger.signFields(["oneboard-v1", "POST", "/v1/sessions", host, phone.deviceID, chBad.nonce])
  }, "src2"), /AUTH_REQUIRED/);

  // Phone login
  const proofPhone = phone.signFields(["oneboard-v1", "POST", "/v1/sessions", host, phone.deviceID, chBad.nonce]);
  const tkPhone = await getHub(phone.deviceID).session(host, {
    deviceID: phone.deviceID,
    nonce: chBad.nonce,
    publicKey: phone.pubB64,
    proof: proofPhone
  }, "src2");
  const hashPhone = b64urlSha256(tkPhone.token);

  // Stranger login
  const chStranger = getHub(stranger.deviceID).challenge(stranger.deviceID, "src3");
  const tkStranger = await getHub(stranger.deviceID).session(host, {
    deviceID: stranger.deviceID,
    nonce: chStranger.nonce,
    publicKey: stranger.pubB64,
    proof: stranger.signFields(["oneboard-v1", "POST", "/v1/sessions", host, stranger.deviceID, chStranger.nonce])
  }, "src3");
  const hashStranger = b64urlSha256(tkStranger.token);

  // Phone sends invite to Mac
  const msgID = "msg_000000000001";
  await getHub(phone.deviceID).handleSignal(hashPhone, JSON.stringify({
    targetID: mac.deviceID,
    sessionID,
    messageID: msgID,
    kind: "invite",
    ciphertext: cipher
  }));

  // Duplicate pending invite for same (sender, session) rejected
  await assert.rejects(() => getHub(phone.deviceID).handleSignal(hashPhone, JSON.stringify({
    targetID: mac.deviceID,
    sessionID,
    messageID: "msg_000000000002",
    kind: "invite",
    ciphertext: cipher
  })), /INVITE_PENDING/);

  // Conflicting replay of same messageID rejected
  await assert.rejects(() => getHub(phone.deviceID).handleSignal(hashPhone, JSON.stringify({
    targetID: mac.deviceID,
    sessionID,
    messageID: msgID,
    kind: "offer",
    ciphertext: cipher
  })), /MESSAGE_CONFLICT/);

  // Stranger cannot read or ack Mac's inbox (isolated DO)
  assert.equal(getHub(stranger.deviceID).backlog(hashStranger).length, 0);
  await getHub(stranger.deviceID).handleSignal(hashStranger, JSON.stringify({
    targetID: phone.deviceID,
    sessionID,
    messageID: msgID,
    kind: "ack"
  }));
  assert.equal(getHub(mac.deviceID).backlog(hashMac).length, 1);

  // Mac sees invite with verified senderID
  const macBacklog = getHub(mac.deviceID).backlog(hashMac);
  assert.equal(macBacklog.length, 1);
  const parsed = JSON.parse(macBacklog[0].frame);
  assert.equal(parsed.senderID, phone.deviceID);
  assert.equal(parsed.ciphertext, cipher);

  // Mac acks invite -> deleted from Mac's inbox
  await getHub(mac.deviceID).handleSignal(hashMac, JSON.stringify({
    targetID: phone.deviceID,
    sessionID,
    messageID: msgID,
    kind: "ack"
  }));
  assert.equal(getHub(mac.deviceID).backlog(hashMac).length, 0);

  // Queue another message and verify TTL sweep clears it after 90s
  await getHub(phone.deviceID).handleSignal(hashPhone, JSON.stringify({
    targetID: mac.deviceID,
    sessionID,
    messageID: "msg_000000000003",
    kind: "offer",
    ciphertext: cipher
  }));
  assert.equal(getHub(mac.deviceID).backlog(hashMac).length, 1);
  now += 95_000;
  getHub(mac.deviceID).sweep();
  assert.equal(getHub(mac.deviceID).db.one("SELECT count(*) AS n FROM inbox").n, 0);
});

test("missing X-OneBoard-Device on WebSocket upgrade is rejected", async () => {
  const req = new Request("https://oneboard-remote-signal.example.workers.dev/v1/signals", {
    method: "GET",
    headers: {
      Upgrade: "websocket",
      Authorization: "Bearer " + "a".repeat(43)
    }
  });
  const resp = await routePublicRequest(req, {});
  assert.equal(resp.status, 400);
});

test("health reports fallback-turn when configured and issueTurnCredentials signs RFC 8489 HMAC", async () => {
  const env = { TURN_HOST: "203.0.113.10", TURN_PORT: "3478", TURN_SECRET: "0123456789abcdef0123456789abcdef" };
  const resp = await routePublicRequest(new Request("https://oneboard-remote-signal.example.workers.dev/v1/health"), env);
  assert.equal(resp.status, 200);
  assert.deepEqual(await resp.json(), { version: 1, mode: "public-signal", relay: "fallback-turn" });

  await assert.rejects(() => issueTurnCredentials("0123456789abcdef0123456789abcdef", {}), /RELAY_UNAVAILABLE/);

  const now = 1_700_000_000_000;
  const creds = await issueTurnCredentials("0123456789abcdef0123456789abcdef", env, now);
  const expectedUser = `${Math.floor((now + 600_000) / 1000)}:0123456789ab`;
  const expectedCred = createHmac("sha1", env.TURN_SECRET).update(expectedUser).digest("base64");
  assert.deepEqual(creds.urls, ["turn:203.0.113.10:3478?transport=udp", "turn:203.0.113.10:3478?transport=tcp"]);
  assert.equal(creds.username, expectedUser);
  assert.equal(creds.credential, expectedCred);
  assert.equal(creds.expiresAt, now + 600_000);
});

test("authorizeTurn enforces auth and per-device rate limit, route requires bearer token", async () => {
  const host = "oneboard-remote-signal.example.workers.dev";
  const dev = makeIdentity();
  const hub = new SignalHubCore(makeDB(), async () => {});
  const ch = hub.challenge(dev.deviceID, "src1");
  const tk = await hub.session(host, {
    deviceID: dev.deviceID,
    nonce: ch.nonce,
    publicKey: dev.pubB64,
    proof: dev.signFields(["oneboard-v1", "POST", "/v1/sessions", host, dev.deviceID, ch.nonce])
  }, "src1");
  const hash = b64urlSha256(tk.token);

  assert.throws(() => hub.authorizeTurn("x".repeat(43), "src1"), /AUTH_REQUIRED/);
  for (let i = 0; i < 6; i++) {
    assert.equal(hub.authorizeTurn(hash, "src1"), dev.deviceID);
  }
  assert.throws(() => hub.authorizeTurn(hash, "src1"), /RATE_LIMITED/);

  const unauthResp = await routePublicRequest(
    new Request("https://oneboard-remote-signal.example.workers.dev/v1/turn-credentials", {
      method: "POST",
      headers: { "X-OneBoard-Device": dev.deviceID }
    }),
    {}
  );
  assert.equal(unauthResp.status, 401);
});

test("routePublicRequest forwards X-OneBoard-Signed-Host for comma-separated env.PROXY_HOST", async () => {
  let capturedSignedHost = null;
  const fakeEnv = {
    PROXY_HOST: "signal.hhdks.top, signal2.hhdks.top",
    SIGNAL_HUB: {
      idFromName: id => id,
      get: () => ({
        fetch: async req => {
          capturedSignedHost = req.headers.get("X-OneBoard-Signed-Host");
          return new Response(JSON.stringify({ ok: true }), { status: 200 });
        }
      })
    }
  };
  const devID = "0123456789abcdef0123456789abcdef";
  await routePublicRequest(new Request("https://oneboard-remote-signal.example.workers.dev/v1/sessions", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-OneBoard-Proxy-Host": "signal.hhdks.top" },
    body: JSON.stringify({ deviceID: devID })
  }), fakeEnv);
  assert.equal(capturedSignedHost, "signal.hhdks.top");

  capturedSignedHost = null;
  await routePublicRequest(new Request("https://oneboard-remote-signal.example.workers.dev/v1/sessions", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-OneBoard-Proxy-Host": "SIGNAL2.HHDKS.TOP" },
    body: JSON.stringify({ deviceID: devID })
  }), fakeEnv);
  assert.equal(capturedSignedHost, "signal2.hhdks.top");

  capturedSignedHost = "sentinel";
  await routePublicRequest(new Request("https://oneboard-remote-signal.example.workers.dev/v1/sessions", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-OneBoard-Proxy-Host": "evil.example.com" },
    body: JSON.stringify({ deviceID: devID })
  }), fakeEnv);
  assert.equal(capturedSignedHost, null);
});

test("GET /v1/endpoints returns 404 when unconfigured and raw JSON with no-store when configured", async () => {
  const missing = await routePublicRequest(
    new Request("https://oneboard-remote-signal.example.workers.dev/v1/endpoints"),
    {}
  );
  assert.equal(missing.status, 404);

  const payload = JSON.stringify({
    format: "oneboard-remote-endpoints-v1",
    version: 1,
    issuedAt: 1700000000000,
    hosts: ["signal.hhdks.top"],
    signature: "AAAA"
  });
  const ok = await routePublicRequest(
    new Request("https://oneboard-remote-signal.example.workers.dev/v1/endpoints"),
    { SIGNED_ENDPOINTS_JSON: payload }
  );
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get("Cache-Control"), "no-store");
  assert.equal(ok.headers.get("X-Content-Type-Options"), "nosniff");
  assert.equal(ok.headers.get("Content-Type"), "application/json");
  assert.equal(await ok.text(), payload);
});
