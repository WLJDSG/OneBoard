import { ensure, id, integer, ServiceError, token, verify } from "./protocol.mjs";

const rates = new Map([["desktop", 6_000_000], ["economy", 2_000_000]]);
const seconds = 120;
const duration = seconds * 1000;

// Never derive an account total from TURN analytics or a local byte counter.
// A separately authorized collector must attest the full, common billing watermark.
export class Relay {
  constructor(account, budget, provider) {
    this.account = account;
    this.db = account.db;
    this.env = account.env;
    this.budget = budget;
    this.provider = provider;
  }

  get configured() {
    return this.env.RELAY_POLICY === "verified-account-v1" &&
      this.env.USAGE_PUBLIC_KEY && this.env.USAGE_PUBLIC_KEY !== this.env.OWNER_PUBLIC_KEY &&
      this.provider.ready && typeof this.budget === "function";
  }

  pause() {
    this.db.query("UPDATE leases SET closed=1 WHERE closed=0");
  }

  invalidate() {
    this.db.query("UPDATE snapshot SET valid=0");
    this.pause();
  }

  async observe(body) {
    ensure(this.configured, 503, "RELAY_DISABLED");
    const { accountID, periodID, periodStart, periodEnd, observedAt, turnBytes, sfuBytes, adapterBytes, proof } = body;
    const used = turnBytes + sfuBytes + adapterBytes;
    const verified = body.complete === true && accountID === this.env.ACCOUNT_ID && id(periodID) &&
      [periodStart, periodEnd, observedAt, turnBytes, sfuBytes, adapterBytes, used].every(integer) &&
      periodStart <= observedAt && observedAt < periodEnd &&
      await verify(this.env.USAGE_PUBLIC_KEY, proof, [
        "oneboard-usage-v1", accountID, periodID, periodStart, periodEnd, observedAt, turnBytes, sfuBytes, adapterBytes
      ]);
    ensure(this.account.active, 403, "SERVICE_DISABLED");
    const previous = this.db.one("SELECT * FROM snapshot");
    const unchangedPeriod = !previous || (previous.period === periodID && previous.starts === periodStart &&
      previous.ends === periodEnd && observedAt > previous.observed && used >= previous.used);
    const nextPeriod = previous && previous.period !== periodID && periodStart >= previous.ends;
    if (!verified || !(unchangedPeriod || nextPeriod) || observedAt > this.account.now() || periodEnd <= this.account.now()) {
      this.invalidate();
      throw new ServiceError(409, "USAGE_UNKNOWN");
    }
    this.db.query("INSERT OR REPLACE INTO snapshot VALUES(1,?,?,?,?,?,1)", periodID, periodStart, periodEnd, observedAt, used);
    // Store the new high-water mark even when its result suspends all leases.
    this.check();
    return { periodID, observedAt, usedBytes: used };
  }

  // Keep the unreported portion of every reservation, even on revocation or lost responses.
  held(observed) {
    const leases = this.db.query("SELECT started,expires,reserved FROM leases WHERE expires>?", observed);
    return leases.reduce((sum, lease) => sum + Math.ceil(
      lease.reserved * (lease.expires - Math.max(observed, lease.started)) / (lease.expires - lease.started)
    ), 0);
  }

  decision(now, rate, ttl) {
    ensure(this.configured, 503, "RELAY_DISABLED");
    const row = this.db.one("SELECT * FROM snapshot WHERE valid=1");
    ensure(row && row.starts <= now, 409, "USAGE_UNKNOWN");
    return this.budget(BigInt(row.used), BigInt(this.held(row.observed)), BigInt(rate), ttl, BigInt(now),
      BigInt(row.observed), BigInt(row.ends), 1);
  }

  check() {
    // Ask the same policy about freshness and the already occupied amount.
    // -3 rejects additional allocations but does not invalidate active ones.
    try {
      const result = this.decision(this.account.now(), 1, 60);
      ensure(result !== -2n, 409, "RELAY_PAUSED");
      ensure(result > 0n || result === -3n, 409, "USAGE_UNKNOWN");
    } catch (error) {
      this.pause();
      throw error;
    }
  }

  requireLease(leaseID, device) {
    const lease = this.db.one("SELECT * FROM leases WHERE lease=?", leaseID);
    ensure(lease && (lease.host === device || lease.peer === device), 403, "LEASE_REQUIRED");
    this.account.pair(lease.host, lease.peer);
    ensure(!lease.closed && lease.expires > this.account.now(), 409, "LEASE_INACTIVE");
    return lease;
  }

  status(device, { accountID, leaseID }) {
    ensure(accountID === this.env.ACCOUNT_ID, 403, "ACCOUNT_CHANGED");
    ensure(leaseID === undefined || (id(leaseID) && leaseID.length === 43));
    const lease = leaseID === undefined ? null : this.requireLease(leaseID, device);
    if (!lease) ensure(this.account.device(device).role !== "viewer", 403, "HOST_REQUIRED");
    this.check();
    const snapshot = this.db.one("SELECT observed,ends,period FROM snapshot WHERE valid=1");
    return {
      policyVersion: 1, serverTime: this.account.now(), observedAt: snapshot.observed,
      periodID: snapshot.period, periodEnd: snapshot.ends,
      lease: lease && {
        leaseID: lease.lease, expiresAt: lease.expires, generation: lease.generation, epoch: lease.epoch,
        hostID: lease.host, peerID: lease.peer, sessionID: lease.session, rateClass: lease.rate
      }
    };
  }

  reserve(host, input, previousID = null) {
    const { requestID, consentVersion } = input;
    ensure(id(requestID) && consentVersion === 1);
    this.check();
    return this.db.atomic(() => {
      const old = previousID ? this.requireLease(previousID, host) : null;
      const now = this.account.now();
      if (old) {
        ensure(old.host === host, 403, "HOST_REQUIRED");
        ensure(old.expires - now <= 45_000, 409, "TOO_EARLY");
      }
      const session = old?.session ?? input.sessionID;
      const peer = old?.peer ?? input.peerID;
      const rate = old?.rate ?? input.rateClass;
      const epoch = old?.epoch ?? input.epoch;
      const generation = (old?.generation ?? 0) + 1;
      ensure(id(session) && id(peer) && rates.has(rate) && integer(epoch) && epoch > 0);
      this.account.pair(host, peer);

      const prior = this.db.one("SELECT * FROM leases WHERE host=? AND request=?", host, requestID);
      if (prior) {
        ensure(prior.peer === peer && prior.epoch === epoch && prior.session === session &&
          prior.rate === rate && prior.generation === generation, 409, "REQUEST_CONFLICT");
        return this.receipt(this.requireLease(prior.lease, host));
      }
      ensure(!this.db.one(
        "SELECT 1 FROM leases WHERE host=? AND peer=? AND session=? AND epoch=? AND generation=?",
        host, peer, session, epoch, generation
      ), 409, "REQUEST_CONFLICT");
      ensure(this.db.one("SELECT count(*) AS n FROM leases").n < 1024, 429, "RATE_LIMITED");
      const active = this.db.one(
        "SELECT count(DISTINCT peer) AS n FROM leases WHERE host=? AND peer<>? AND closed=0 AND expires>?",
        host, peer, now
      );
      ensure(active.n < 3, 409, "RECEIVER_LIMIT");
      if (!old) {
        ensure(!this.db.one(
          "SELECT 1 FROM leases WHERE host=? AND peer=? AND closed=0 AND expires>?", host, peer, now
        ), 409, "LEASE_EXISTS");
      }

      const reserved = this.decision(now, rates.get(rate), seconds);
      ensure(reserved !== -3n, 409, "RESERVATION_DENIED");
      ensure(reserved > 0n && reserved <= BigInt(Number.MAX_SAFE_INTEGER), 409, "USAGE_UNKNOWN");
      const lease = token();
      const expires = now + duration;
      this.db.query("INSERT INTO leases VALUES (?,?,?,?,?,?,?,?,?,?,?,0)",
        lease, host, peer, session, epoch, generation, requestID, rate, now, expires, Number(reserved));
      return this.receipt({ lease, expires, generation, reserved: Number(reserved) });
    });
  }

  receipt(row) {
    return { leaseID: row.lease, expiresAt: row.expires, generation: row.generation, reservedBytes: row.reserved, policyVersion: 1 };
  }

  async credentials(leaseID, device, requestID, ticketHash) {
    ensure(id(requestID));
    this.check();
    const ttl = this.db.atomic(() => {
      const row = this.requireLease(leaseID, device);
      // Leave room for the bounded request to reach the issuer before the reservation ends.
      const ttl = Math.floor((row.expires - this.account.now()) / 1000) - 5;
      ensure(ttl >= 60, 409, "CREDENTIAL_WINDOW_CLOSED");
      const prior = this.db.one(
        "SELECT * FROM credentials WHERE device=? AND (lease=? OR request=?)", device, leaseID, requestID
      );
      if (prior) {
        ensure(prior.request === requestID && prior.lease === leaseID, 409, "REQUEST_CONFLICT");
        throw new ServiceError(409, prior.status === "issuing" ? "ISSUANCE_PENDING" : "CREDENTIAL_NOT_REPLAYABLE");
      }
      this.db.query("INSERT INTO credentials VALUES(?,?,?,NULL,'issuing')", leaseID, device, requestID);
      return ttl;
    });

    // No network I/O in the Durable Object transaction. On ambiguous failure the
    // lease stays charged and another key is not minted for the same request.
    const deadline = this.account.now() + ttl * 1000;
    let credential;
    try {
      credential = await this.provider.issue(ttl, token());
    } catch (error) {
      this.db.query("UPDATE credentials SET status='unknown' WHERE lease=? AND device=?", leaseID, device);
      throw error;
    }
    this.db.query("UPDATE credentials SET username=?, status='issued' WHERE lease=? AND device=?",
      credential.username, leaseID, device);
    try {
      this.check();
      this.account.authenticate(ticketHash);
      this.requireLease(leaseID, device);
      ensure(deadline > this.account.now(), 409, "CREDENTIAL_EXPIRED");
    } catch (error) {
      this.close(leaseID);
      throw error;
    }
    return { iceServers: [credential], expiresAt: deadline };
  }

  close(leaseID) {
    this.db.query("UPDATE leases SET closed=1 WHERE lease=?", leaseID);
  }

  release(leaseID, device) {
    const row = this.db.one("SELECT * FROM leases WHERE lease=?", leaseID);
    ensure(row && (row.peer === device || row.host === device), 403, "LEASE_REQUIRED");
    this.close(leaseID);
  }

  // Keep retries bounded. A pending revocation is never reported as delivered.
  async revokePending() {
    const pending = this.db.query(
      "SELECT c.lease,c.device,c.username FROM credentials c JOIN leases l ON l.lease=c.lease " +
      "WHERE l.closed=1 AND l.expires>? AND c.status='issued' LIMIT 4", this.account.now()
    );
    await Promise.all(pending.map(async item => {
      try {
        await this.provider.revoke(item.username);
        this.db.query("UPDATE credentials SET status='revoked', username=NULL WHERE lease=? AND device=?",
          item.lease, item.device);
      } catch {
        // The next alarm retries until expiry. No credential or upstream error is logged.
      }
    }));
  }
}
