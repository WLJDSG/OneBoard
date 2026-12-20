import { decode, digest, ensure, id, token, verify } from "./protocol.mjs";

const schema = [
  "CREATE TABLE IF NOT EXISTS owner (singleton INTEGER PRIMARY KEY CHECK(singleton=1), account TEXT NOT NULL, device TEXT NOT NULL, pub TEXT NOT NULL, disabled INTEGER NOT NULL DEFAULT 0)",
  "CREATE TABLE IF NOT EXISTS devices (device TEXT PRIMARY KEY, pub TEXT NOT NULL UNIQUE, role TEXT NOT NULL, host TEXT NOT NULL, revoked INTEGER NOT NULL DEFAULT 0)",
  "CREATE TABLE IF NOT EXISTS tickets (hash TEXT PRIMARY KEY, device TEXT NOT NULL, expires INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS challenges (nonce TEXT PRIMARY KEY, device TEXT NOT NULL, expires INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS rates (bucket TEXT PRIMARY KEY, count INTEGER NOT NULL, expires INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS signals (sender TEXT NOT NULL, target TEXT NOT NULL, session TEXT NOT NULL, message TEXT NOT NULL, kind TEXT NOT NULL, frame TEXT NOT NULL, expires INTEGER NOT NULL, PRIMARY KEY(sender,message))",
  "CREATE TABLE IF NOT EXISTS snapshot (singleton INTEGER PRIMARY KEY CHECK(singleton=1), period TEXT NOT NULL, starts INTEGER NOT NULL, ends INTEGER NOT NULL, observed INTEGER NOT NULL, used INTEGER NOT NULL, valid INTEGER NOT NULL)",
  "CREATE TABLE IF NOT EXISTS leases (lease TEXT PRIMARY KEY, host TEXT NOT NULL, peer TEXT NOT NULL, session TEXT NOT NULL, epoch INTEGER NOT NULL, generation INTEGER NOT NULL, request TEXT NOT NULL, rate TEXT NOT NULL, started INTEGER NOT NULL, expires INTEGER NOT NULL, reserved INTEGER NOT NULL, closed INTEGER NOT NULL DEFAULT 0, UNIQUE(host,request), UNIQUE(host,peer,session,epoch,generation))",
  "CREATE TABLE IF NOT EXISTS credentials (lease TEXT NOT NULL, device TEXT NOT NULL, request TEXT NOT NULL, username TEXT, status TEXT NOT NULL, PRIMARY KEY(lease,device), UNIQUE(device,request))"
];

export class Account {
  constructor(db, env, clock = Date.now) {
    this.db = db;
    this.env = env;
    this.now = clock;
    ensure(id(env.OWNER_DEVICE_ID) && /^[a-f0-9]{32}$/.test(env.ACCOUNT_ID), 503, "NOT_CONFIGURED");
    decode(env.OWNER_PUBLIC_KEY, 32);
    db.atomic(() => {
      for (const query of schema) db.query(query);
      const owner = db.one("SELECT * FROM owner WHERE singleton=1");
      if (!owner) {
        db.query("INSERT INTO owner(singleton,account,device,pub) VALUES(1,?,?,?)",
          env.ACCOUNT_ID, env.OWNER_DEVICE_ID, env.OWNER_PUBLIC_KEY);
        db.query("INSERT INTO devices(device,pub,role,host) VALUES(?,?,'owner',?)",
          env.OWNER_DEVICE_ID, env.OWNER_PUBLIC_KEY, env.OWNER_DEVICE_ID);
      } else {
        ensure(owner.account === env.ACCOUNT_ID && owner.device === env.OWNER_DEVICE_ID &&
          owner.pub === env.OWNER_PUBLIC_KEY, 409, "ACCOUNT_CHANGED");
      }
    });
  }

  get active() {
    return this.db.one("SELECT disabled FROM owner WHERE singleton=1").disabled === 0;
  }

  sweep() {
    const now = this.now();
    this.db.query("DELETE FROM rates WHERE expires<=?", now);
    this.db.query("DELETE FROM challenges WHERE expires<=?", now);
    this.db.query("DELETE FROM tickets WHERE expires<=?", now);
    this.db.query("DELETE FROM signals WHERE expires<=?", now);
    // A snapshot covers a lease only once the accounting watermark passes its entire interval.
    // Never drop an unaccounted reservation merely because the client disconnected.
    const cutoff = this.db.one("SELECT observed FROM snapshot WHERE valid=1")?.observed ?? 0;
    const settled = Math.min(now - 600_000, cutoff);
    this.db.query("DELETE FROM credentials WHERE lease IN (SELECT lease FROM leases WHERE expires<=?)", settled);
    this.db.query("DELETE FROM leases WHERE expires<=?", settled);
  }

  limit(bucket, maximum) {
    const now = this.now();
    this.db.query("DELETE FROM rates WHERE bucket=? AND expires<=?", bucket, now);
    const existing = this.db.one("SELECT count FROM rates WHERE bucket=?", bucket);
    if (!existing) {
      ensure(this.db.one("SELECT count(*) AS n FROM rates").n < 512, 429, "RATE_LIMITED");
      this.db.query("INSERT INTO rates VALUES(?,1,?)", bucket, now + 60_000);
    } else {
      ensure(existing.count < maximum, 429, "RATE_LIMITED");
      this.db.query("UPDATE rates SET count=count+1 WHERE bucket=?", bucket);
    }
  }

  challenge(device) {
    ensure(this.active, 403, "SERVICE_DISABLED");
    ensure(id(device));
    const nonce = token();
    const expiresAt = this.now() + 30_000;
    if (this.db.one("SELECT 1 FROM devices WHERE device=? AND revoked=0", device)) {
      this.limit("challenge:" + device, 12);
      this.db.query("INSERT INTO challenges VALUES(?,?,?)", nonce, device, expiresAt);
    }
    return { nonce, expiresAt };
  }

  async session(hostname, { deviceID, nonce, proof }) {
    ensure(id(deviceID) && id(nonce));
    const record = this.db.one(
      "DELETE FROM challenges WHERE device=? AND nonce=? AND expires>? RETURNING device", deviceID, nonce, this.now()
    );
    ensure(record, 401, "AUTH_REQUIRED");
    const { pub } = this.device(deviceID);
    const verified = await verify(pub, proof, ["oneboard-v1", "POST", "/v1/sessions", hostname, deviceID, nonce]);
    const value = token();
    const hash = await digest(value);
    // Recheck after every asynchronous boundary that precedes issuance.
    ensure(verified && this.active && this.device(deviceID).pub === pub, 401, "AUTH_REQUIRED");
    const expiresAt = this.now() + 300_000;
    this.db.atomic(() => {
      this.db.query("DELETE FROM tickets WHERE device=?", deviceID);
      this.db.query("INSERT INTO tickets VALUES(?,?,?)", hash, deviceID, expiresAt);
    });
    return { token: value, expiresAt };
  }

  device(device) {
    const row = this.db.one("SELECT * FROM devices WHERE device=? AND revoked=0", device);
    ensure(row, 403, "PEER_REVOKED");
    return row;
  }

  authenticate(hash) {
    ensure(this.active, 403, "SERVICE_DISABLED");
    const ticket = this.db.one("SELECT * FROM tickets WHERE hash=? AND expires>?", hash, this.now());
    ensure(ticket, 401, "AUTH_REQUIRED");
    return this.device(ticket.device);
  }

  pair(host, viewer) {
    ensure(host !== viewer && this.device(host).role !== "viewer", 403, "PAIR_REQUIRED");
    const peer = this.device(viewer);
    ensure(peer.host === host || (peer.role === "owner" && this.device(host).host === viewer), 403, "PAIR_REQUIRED");
  }

  register(device, { role, publicKey, hostID = this.env.OWNER_DEVICE_ID }) {
    ensure(id(device) && id(hostID) && ["viewer", "host"].includes(role) && device !== hostID);
    decode(publicKey, 32);
    ensure(this.device(hostID).role !== "viewer", 403, "PAIR_REQUIRED");
    const prior = this.db.one("SELECT * FROM devices WHERE device=? OR pub=?", device, publicKey);
    if (prior) {
      ensure(prior.revoked === 0 && prior.device === device && prior.host === hostID && prior.role === role &&
        prior.pub === publicKey, 409, "DEVICE_CONFLICT");
    } else {
      ensure(this.db.one("SELECT COUNT(*) AS n FROM devices").n < 64, 409, "DEVICE_LIMIT");
      this.db.query("INSERT INTO devices(device,pub,role,host) VALUES(?,?,?,?)", device, publicKey, role, hostID);
    }
    return { deviceID: device, role };
  }

  revoke(device) {
    ensure(id(device) && device !== this.env.OWNER_DEVICE_ID);
    this.db.atomic(() => {
      this.db.query("UPDATE devices SET revoked=1 WHERE device=?", device);
      this.db.query("DELETE FROM tickets WHERE device=?", device);
      this.db.query("DELETE FROM challenges WHERE device=?", device);
      this.db.query("DELETE FROM signals WHERE sender=? OR target=?", device, device);
      this.db.query("UPDATE leases SET closed=1 WHERE host=? OR peer=?", device, device);
    });
  }

  disable() {
    this.db.atomic(() => {
      this.db.query("UPDATE owner SET disabled=1");
      this.db.query("DELETE FROM tickets");
      this.db.query("DELETE FROM challenges");
      this.db.query("DELETE FROM signals");
      this.db.query("UPDATE leases SET closed=1");
    });
  }
}
