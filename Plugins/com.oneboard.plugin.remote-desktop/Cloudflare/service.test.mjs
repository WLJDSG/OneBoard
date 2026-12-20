import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { DatabaseSync } from "node:sqlite";
import { digest, encode, token, utf8 } from "./protocol.mjs";
import { PersonalService } from "./service.mjs";
import { CloudflareTurn } from "./turn.mjs";

const invitationOnly = process.env.ONEBOARD_INVITATION_ONLY === "1";
const wasm = process.env.ONEBOARD_REMOTE_WASM || new URL(
  "../../../CoreRust/target/wasm32-unknown-unknown/release/oneboard_remote.wasm", import.meta.url
);
const policy = invitationOnly ? null : (await WebAssembly.instantiate(await readFile(wasm))).instance.exports;
const budget = policy?.ob_remote_budget_v1;
const relayTest = invitationOnly ? test.skip : test;
const origin = "https://personal.example.invalid";
const API = "/v1/relay/leases";

class SQLite {
  constructor() {
    this.db = new DatabaseSync(":memory:");
  }

  query(statement, ...args) {
    return this.db.prepare(statement).all(...args);
  }

  one(statement, ...args) {
    return this.query(statement, ...args)[0];
  }

  atomic(fn) {
    this.db.exec("BEGIN IMMEDIATE");
    try {
      const result = fn();
      this.db.exec("COMMIT");
      return result;
    } catch (error) {
      this.db.exec("ROLLBACK");
      throw error;
    }
  }
}

async function identity() {
  const keypair = await crypto.subtle.generateKey("Ed25519", true, ["sign", "verify"]);
  return {
    id: token(), publicKey: encode(new Uint8Array(await crypto.subtle.exportKey("raw", keypair.publicKey))),
    async sign(lines) {
      const bytes = await crypto.subtle.sign("Ed25519", keypair.privateKey, utf8(lines.join("\n")));
      return encode(new Uint8Array(bytes));
    }
  };
}

async function fixture(t, opt = {}) {
  const db = new SQLite();
  t.after(() => db.db.close());
  const owner = await identity();
  const monitor = await identity();
  const env = {
    OWNER_DEVICE_ID: owner.id, OWNER_PUBLIC_KEY: owner.publicKey,
    ACCOUNT_ID: "1".repeat(32), USAGE_PUBLIC_KEY: monitor.publicKey,
    RELAY_POLICY: "verified-account-v1", TURN_KEY_ID: token(), TURN_KEY_API_TOKEN: token(), ...opt
  };
  const time = { now: 2_000_000_000_000 };
  const period = { id: token(), start: time.now - 5_000, end: time.now + 30 * 86_400_000 };
  const sent = [];
  const relay = new CloudflareTurn(env, async (url, options) => {
    assert.ok(url.startsWith("https://rtc.live.cloudflare.com/v1/turn/keys/" + env.TURN_KEY_ID + "/credentials/"));
    assert.equal(options.headers.Authorization, "Bearer " + env.TURN_KEY_API_TOKEN);
    assert.equal(options.redirect, "error");
    sent.push({ url, options });
    if (url.endsWith("/revoke")) return new Response(null, { status: 204 });
    return Response.json({ iceServers: [
      { urls: ["stun:stun.cloudflare.com:3478"] },
      { username: "issued-" + sent.length, credential: "never-store-this-password",
        urls: ["turns:turn.cloudflare.com:443?transport=tcp", "turn:untrusted.example.invalid"] }
    ] });
  });
  const service = new PersonalService(db, env, budget, relay, () => time.now);
  async function call(path, body, auth = owner, method = "POST") {
    const headers = { "Content-Type": "application/json" };
    if (auth?.ticket) headers.Authorization = "Bearer " + auth.ticket;
    const request = new Request(origin + path, { method, headers, body: JSON.stringify(body) });
    const response = await service.dispatch(request);
    assert.equal(response.headers.get("Cache-Control"), "no-store");
    return { status: response.status, ...await response.json() };
  }
  async function proof(who) {
    const { nonce } = await call("/v1/challenges", { deviceID: who.id }, null);
    const signature = await who.sign(["oneboard-v1", "POST", "/v1/sessions", new URL(origin).hostname, who.id, nonce]);
    return { deviceID: who.id, nonce, proof: signature };
  }
  async function login(who) {
    const ticket = await call("/v1/sessions", await proof(who), null);
    assert.equal(ticket.status, 200);
    who.ticket = ticket.token;
    who.hash = await digest(ticket.token);
  }
  async function add(role = "viewer", hostID = owner.id) {
    const user = await identity();
    const result = await call("/v1/devices/" + user.id, { role, publicKey: user.publicKey, hostID }, owner, "PUT");
    assert.equal(result.status, 200);
    await login(user);
    return user;
  }
  async function usage(turnBytes, overrides = {}, reporter = monitor) {
    const body = {
      accountID: env.ACCOUNT_ID, periodID: period.id, periodStart: period.start, periodEnd: period.end,
      observedAt: time.now, turnBytes, sfuBytes: 0, adapterBytes: 0, complete: true, ...overrides
    };
    body.proof = await reporter.sign(["oneboard-usage-v1", body.accountID, body.periodID, body.periodStart, body.periodEnd,
      body.observedAt, body.turnBytes, body.sfuBytes, body.adapterBytes]);
    return call("/v1/usage", body, owner, "PUT");
  }
  await login(owner);
  return { env, db, time, period, sent, service, call, owner, proof, login, add, usage, relay };
}

const lease = viewer => ({
  peerID: viewer.id, sessionID: token(), epoch: 1, consentVersion: 1, rateClass: "desktop", requestID: token()
});

test("owner binding cannot be replaced by a different environment or the first caller", async t => {
  const { env, db, call, owner } = await fixture(t);
  assert.throws(() => new PersonalService(db, { ...env, OWNER_PUBLIC_KEY: token() }), /ACCOUNT_CHANGED/);
  const stranger = await identity();
  const nonce = (await call("/v1/challenges", { deviceID: stranger.id }, null)).nonce;
  assert.equal((await call("/v1/sessions", { nonce, deviceID: stranger.id, proof: token() }, null)).status, 401);
  assert.equal((await call("/v1/devices/" + owner.id + "/revoke", {})).status, 400);
  assert.equal((await call("/v1/sessions?secret=not-allowed", {}, null)).status, 403);
  assert.equal((await call("/v1/service/disable", {}, null)).status, 401);
});

test("challenge binds the correct device, expires, and cannot be replayed", async t => {
  const { owner, time, call, proof, login } = await fixture(t);
  const first = await proof(owner);
  assert.equal((await call("/v1/sessions", first, null)).status, 200);
  assert.equal((await call("/v1/sessions", first, null)).status, 401);
  assert.equal((await call("/v1/service/disable", {})).status, 401);
  const later = await proof(owner);
  time.now += 30_001;
  assert.equal((await call("/v1/sessions", later, null)).status, 401);
  await login(owner);
  time.now += 300_000;
  assert.equal((await call("/v1/service/disable", {})).status, 401);
});

test("device isolation, encrypted envelope replay, delivery acknowledgment and revocation", async t => {
  const { service, add, call, owner } = await fixture(t);
  const viewer = await add();
  const other = await add();
  const frame = {
    kind: "invite", targetID: owner.id, senderID: other.id, messageID: token(), sessionID: token(), ciphertext: token()
  };
  assert.throws(() => service.signal(viewer.hash, JSON.stringify({ ...frame, targetID: other.id })), /PAIR_REQUIRED/);
  assert.throws(() => service.signal(viewer.hash, JSON.stringify({ ...frame, ciphertext: "plain text" })), /INVALID/);
  assert.equal(JSON.parse(service.signal(viewer.hash, JSON.stringify(frame)).frame).senderID, viewer.id);
  assert.equal(service.signal(viewer.hash, JSON.stringify(frame)), null);
  assert.throws(() => service.signal(viewer.hash, JSON.stringify({ ...frame, messageID: token() })), /INVITE_PENDING/);
  assert.equal(service.backlog(owner.hash).length, 1);
  assert.equal(service.backlog(other.hash).length, 0);
  service.signal(owner.hash, JSON.stringify({ ...frame, kind: "ack", targetID: viewer.id }));
  assert.equal(service.backlog(owner.hash).length, 0);
  assert.equal((await call("/v1/devices/" + other.id + "/revoke", {}, viewer)).status, 403);
  assert.equal((await call("/v1/devices/" + viewer.id + "/revoke", {})).status, 200);
  assert.throws(() => service.signal(viewer.hash, JSON.stringify(frame)), /AUTH_REQUIRED/);
  assert.equal((await call("/v1/service/disable", {})).status, 200);
  assert.equal((await call("/v1/challenges", { deviceID: owner.id })).error, "SERVICE_DISABLED");
});

test("temporary storage and request sizes are bounded", async t => {
  const { service, time, add, owner, call, db } = await fixture(t);
  const viewer = await add();
  assert.equal((await call("/v1/service/disable", { junk: "X".repeat(8193) })).status, 413);
  for (let i = 0; i < 128; i++) {
    service.signal(viewer.hash, JSON.stringify({
      targetID: owner.id, kind: "candidate", sessionID: token(), messageID: token(), ciphertext: token()
    }));
  }
  assert.throws(() => service.signal(viewer.hash, JSON.stringify({
    targetID: owner.id, kind: "candidate", sessionID: token(), messageID: token(), ciphertext: token()
  })), /QUEUE_FULL/);
  time.now += 90_000;
  service.maintenance();
  assert.equal(db.one("SELECT count(*) AS n FROM signals").n, 0);
});

test("default invitation-only mode cannot sign TURN credentials", async t => {
  const { add, call, sent, usage } = await fixture(t, { RELAY_POLICY: "disabled" });
  const viewer = await add();
  assert.equal((await usage(0)).error, "RELAY_DISABLED");
  assert.equal((await call(API, lease(viewer))).error, "RELAY_DISABLED");
  assert.equal(sent.length, 0);
});

relayTest("usage watermark requires complete, fresh, independently signed, monotonic coverage", async t => {
  const { add, owner, call, usage, time } = await fixture(t);
  const viewer = await add();
  assert.equal((await call(API, lease(viewer))).error, "USAGE_UNKNOWN");
  assert.equal((await usage(0, {}, owner)).error, "USAGE_UNKNOWN");
  assert.equal((await usage(0, { complete: false })).error, "USAGE_UNKNOWN");
  assert.equal((await usage(4, { observedAt: time.now + 1 })).error, "USAGE_UNKNOWN");
  assert.equal((await usage(2)).status, 200);
  assert.equal((await usage(1)).error, "USAGE_UNKNOWN");
  time.now += 1;
  assert.equal((await usage(1)).error, "USAGE_UNKNOWN");
  assert.equal((await call(API, lease(viewer))).error, "USAGE_UNKNOWN");
  assert.equal((await usage(10)).status, 200);
  time.now += 90_001;
  assert.equal((await call(API, lease(viewer))).error, "USAGE_UNKNOWN");
});

relayTest("Rust ABI and atomic 799.85 GB race across two Macs, no duplicate reservation", async t => {
  assert.equal(policy.ob_remote_abi_version(), 1);
  const { db, add, call, usage } = await fixture(t);
  const secondMac = await add("host");
  const mobile = await add();
  const tablet = await add("viewer", secondMac.id);
  const first = lease(mobile), second = lease(tablet);
  assert.equal((await usage(799_000_000_000, { sfuBytes: 800_000_000, adapterBytes: 50_000_000 })).status, 200);
  const results = await Promise.all([call(API, first), call(API, second, secondMac)]);
  assert.deepEqual(results.map(r => r.status).sort(), [200, 409]);
  const accepted = results.find(r => r.status === 200);
  assert.equal(accepted.reservedBytes, 112_500_000);
  assert.equal(results.find(r => r.status === 409).error, "RESERVATION_DENIED");
  const retry = results[0].status === 200 ? await call(API, first) : await call(API, second, secondMac);
  assert.equal(retry.leaseID, accepted.leaseID);
  assert.equal(db.one("SELECT count(*) AS n FROM leases").n, 1);
});

relayTest("status verifies the account, both endpoints, live lease and signed watermark", async t => {
  const { env, owner, add, call, usage, time } = await fixture(t);
  const viewer = await add();
  const stranger = await add();
  const path = "/v1/relay/status";
  const check = { accountID: env.ACCOUNT_ID };
  assert.equal((await call(path, check)).error, "USAGE_UNKNOWN");
  await usage(1);
  assert.equal((await call(path, { accountID: "0".repeat(32) })).error, "ACCOUNT_CHANGED");
  assert.equal((await call(path, check, viewer)).error, "HOST_REQUIRED");
  assert.equal((await call(path, check)).lease, null);
  const input = lease(viewer);
  const { leaseID } = await call(API, input);
  const query = { ...check, leaseID };
  const state = await call(path, query, viewer);
  assert.equal(state.observedAt, time.now);
  assert.equal(state.lease.hostID, owner.id);
  assert.equal(state.lease.peerID, viewer.id);
  assert.equal(state.lease.sessionID, input.sessionID);
  assert.equal(state.usedBytes, undefined);
  assert.equal((await call(path, query, stranger)).error, "LEASE_REQUIRED");
  time.now += 90_001;
  assert.equal((await call(path, query)).error, "USAGE_UNKNOWN");
  assert.equal((await call(path, query, viewer)).error, "LEASE_INACTIVE");
});

relayTest("issued credentials are scoped, not persisted, single-use, and actively revoked", async t => {
  const { db, add, call, sent, usage, service } = await fixture(t);
  const viewer = await add();
  const other = await add();
  await usage(0);
  const payload = lease(viewer);
  const session = await call(API, payload);
  assert.equal((await call(API, { ...payload, sessionID: token() })).error, "REQUEST_CONFLICT");
  const path = API + "/" + session.leaseID;
  const request = { requestID: token() };
  assert.equal((await call(path + "/credentials", request, other)).status, 403);
  const credential = await call(path + "/credentials", request, viewer);
  assert.deepEqual(credential.iceServers[0].urls, ["turns:turn.cloudflare.com:443?transport=tcp"]);
  assert.equal(JSON.parse(sent[0].options.body).ttl, 115);
  assert.equal((await call(path + "/credentials", request, viewer)).error, "CREDENTIAL_NOT_REPLAYABLE");
  assert.equal((await call(path + "/credentials", { requestID: token() }, viewer)).error, "REQUEST_CONFLICT");
  assert.ok(!JSON.stringify(db.query("SELECT * FROM credentials")).includes("never-store-this-password"));
  assert.equal((await call(path + "/release", {}, viewer)).status, 200);
  assert.equal((await call(path + "/release", {}, viewer)).status, 200);
  await service.relay.revokePending();
  assert.equal(sent.length, 2);
  assert.ok(sent[1].url.endsWith("issued-1/revoke"));
  assert.equal(service.relay.held(service.account.now()), 112_500_000);
});

relayTest("renewal reserves overlap, rejects early renewal, and suspends on shared usage", async t => {
  const { db, add, call, owner, usage, time, service } = await fixture(t);
  const viewer = await add();
  await usage(0);
  const first = await call(API, lease(viewer));
  const path = API + "/" + first.leaseID + "/renew";
  const next = { requestID: token(), consentVersion: 1 };
  assert.equal((await call(path, next, owner)).error, "TOO_EARLY");
  time.now += 75_000;
  await usage(10);
  const second = await call(path, next);
  assert.equal(second.generation, 2);
  assert.notEqual(second.leaseID, first.leaseID);
  assert.equal(service.relay.held(time.now), 154_687_500);
  assert.equal((await call(path, next)).leaseID, second.leaseID);
  time.now += 1;
  assert.equal((await usage(799_999_999_999, { sfuBytes: 1 })).error, "RELAY_PAUSED");
  assert.equal(db.one("SELECT count(*) AS n FROM leases WHERE closed=0").n, 0);
  assert.equal((await call(API + "/" + second.leaseID + "/credentials", { requestID: token() })).error, "RELAY_PAUSED");
});

relayTest("unknown provider response never causes a second key or an early budget refund", async t => {
  const { add, call, usage, relay, service } = await fixture(t);
  const viewer = await add();
  await usage(0);
  const active = await call(API, lease(viewer));
  const path = API + "/" + active.leaseID + "/credentials";
  let tries = 0;
  relay.send = async () => { tries++; throw new Error("timeout"); };
  const request = { requestID: token() };
  assert.equal((await call(path, request)).error, "TURN_UNREACHABLE");
  assert.equal((await call(path, request)).error, "CREDENTIAL_NOT_REPLAYABLE");
  assert.equal(tries, 1);
  assert.equal(service.relay.held(service.account.now()), 112_500_000);
});

relayTest("period rollover is accepted only after the signed boundary, no automatic restart", async t => {
  const { add, call, usage, period, time, owner, login } = await fixture(t);
  const viewer = await add();
  await usage(10);
  const approved = await call(API, lease(viewer));
  const next = { periodID: token(), periodStart: period.end, periodEnd: period.end + 28 * 86_400_000 };
  assert.equal((await usage(0, next)).error, "USAGE_UNKNOWN");
  time.now = period.end + 1;
  await login(owner);
  assert.equal((await usage(0, next)).status, 200);
  assert.equal((await call(API + "/" + approved.leaseID + "/credentials", { requestID: token() })).error, "LEASE_INACTIVE");
  assert.equal((await call(API, lease(viewer))).status, 200);
});
