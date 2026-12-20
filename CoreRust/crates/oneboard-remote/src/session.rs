//! One authority per host, shared by all of its authenticated peer connections.
//! Opaque integer handles avoid use-after-free on late callbacks. There is no
//! pointer dereference, networking, persistence, or callback into platform code.

use crate::protocol::{Envelope, Invitations, Negotiation};
use std::sync::Mutex;

const MAX_HOSTS: usize = 16;
const MAX_VIEWERS: usize = 3;
const CONTROL_MS: u64 = 6_000;
const RECONNECT_MS: u64 = 30_000;

const ALLOW_VIEW: u32 = 1;
const GRANT_CONTROL: u32 = 2;
const REVOKE_CONTROL: u32 = 3;
const REMOVE_PEER: u32 = 4;
const STOP: u32 = 5;
const HEARTBEAT: u32 = 6;
const INPUT: u32 = 7;
const POLL: u32 = 8;
const SUSPEND: u32 = 9;
const RESUME_VIEW: u32 = 10;
const CONTROLLER: u32 = 11;

const ACCEPT: i64 = 1;
const RELEASE: i64 = 2;
const REJECT: i64 = -1;
const REJECT_RELEASE: i64 = -2;

/// Evaluate only an explicit, host-owned grant for a verified pair. This does
/// not assign the input lease, restore old presses or accept incoming files.
/// The host re-evaluates the current record before use and on expiry/revocation.
#[no_mangle]
pub extern "C" fn ob_remote_access_v1(
    mode: u32,
    grants: u32,
    verified: u32,
    now_ms: u64,
    issued_ms: u64,
    expires_ms: u64,
) -> u32 {
    const VIEW: u32 = 1;
    const CONTROL: u32 = 2;
    const FILES: u32 = 4;
    const DESKTOP: u32 = 8;
    if verified != 1
        || issued_ms == 0
        || issued_ms > now_ms
        || grants & VIEW == 0
        || grants & !(VIEW | CONTROL | FILES | DESKTOP) != 0
        || (grants & DESKTOP != 0 && grants & CONTROL == 0)
    {
        return 0;
    }
    match mode {
        1 if expires_ms == 0 => grants,
        2 if now_ms < expires_ms => grants,
        _ => 0,
    }
}

struct Viewer {
    id: u64,
    suspended_at: Option<u64>,
    negotiation: Negotiation,
}

struct ControlLease {
    peer: u64,
    epoch: u64,
    heartbeat_at: u64,
    heartbeat_seq: u64,
    // Separate sequence spaces: reliable input, pointer motion, fixed actions.
    last_input: [u64; 3],
}

#[derive(Default)]
struct Host {
    viewers: Vec<Viewer>,
    invitations: Invitations,
    highest_peer: u64,
    next_epoch: u64,
    last_time: u64,
    control: Option<ControlLease>,
}

impl Host {
    fn stop(&mut self) {
        self.control = None;
        self.viewers.clear();
        // Never recycle IDs, even after stopping the final peer.
    }

    fn expire(&mut self, now: u64) -> bool {
        self.viewers.retain(|v| {
            !v.suspended_at
                .is_some_and(|t| now.saturating_sub(t) >= RECONNECT_MS)
        });
        let expired = self
            .control
            .as_ref()
            .is_some_and(|c| now.saturating_sub(c.heartbeat_at) >= CONTROL_MS);
        if expired {
            self.control = None;
        }
        expired
    }

    fn dispatch(&mut self, op: u32, peer: u64, epoch: u64, seq: u64, arg: u64, now: u64) -> i64 {
        // The clock is local. A regression invalidates every lease; never use a
        // remote timestamp or a previous heartbeat to extend the deadline.
        if now < self.last_time {
            self.stop();
            return REJECT_RELEASE;
        }
        self.last_time = now;
        let expired = self.expire(now);
        if expired && !matches!(op, STOP | REMOVE_PEER | REVOKE_CONTROL | POLL | SUSPEND) {
            return REJECT_RELEASE;
        }

        let controller = self.control.as_ref().map_or(0, |c| c.peer);
        let mut release = expired;
        let reject = if expired { REJECT_RELEASE } else { REJECT };
        match op {
            ALLOW_VIEW => {
                if peer <= self.highest_peer
                    || peer > i64::MAX as u64
                    || self.viewers.len() >= MAX_VIEWERS
                {
                    return reject;
                }
                self.highest_peer = peer;
                self.viewers.push(Viewer {
                    id: peer,
                    suspended_at: None,
                    negotiation: Negotiation::default(),
                });
            }
            GRANT_CONTROL => {
                // Handoff is always two-phase. Revoke, wait for the event
                // agent's key-up acknowledgement, then issue a fresh epoch.
                if self.control.is_some()
                    || self.next_epoch == i64::MAX as u64
                    || !self
                        .viewers
                        .iter()
                        .any(|v| v.id == peer && v.suspended_at.is_none())
                {
                    return reject;
                }
                self.next_epoch += 1;
                self.control = Some(ControlLease {
                    peer,
                    epoch: self.next_epoch,
                    heartbeat_at: now,
                    heartbeat_seq: 0,
                    last_input: [0; 3],
                });
                return self.next_epoch as i64;
            }
            REVOKE_CONTROL => {
                if peer != 0 && peer != controller {
                    return reject;
                }
                release |= self.control.take().is_some();
            }
            REMOVE_PEER => {
                let Some(index) = self.viewers.iter().position(|v| v.id == peer) else {
                    return reject;
                };
                self.viewers.swap_remove(index);
                if controller == peer {
                    self.control = None;
                    release = true;
                }
            }
            STOP => {
                self.stop();
                release = true;
            }
            HEARTBEAT | INPUT => {
                let Some(lease) = self.control.as_mut() else {
                    return reject;
                };
                if peer != lease.peer || epoch != lease.epoch {
                    return reject;
                }
                if op == HEARTBEAT {
                    if seq <= lease.heartbeat_seq {
                        return reject;
                    }
                    lease.heartbeat_at = now;
                    lease.heartbeat_seq = seq;
                } else {
                    if arg >= lease.last_input.len() as u64 {
                        return reject;
                    }
                    let channel = &mut lease.last_input[arg as usize];
                    if seq <= *channel {
                        return reject;
                    }
                    *channel = seq;
                }
            }
            POLL => {}
            SUSPEND | RESUME_VIEW => {
                let Some(viewer) = self.viewers.iter_mut().find(|v| v.id == peer) else {
                    return reject;
                };
                if op == SUSPEND {
                    viewer.negotiation.close();
                    // Duplicate disconnects must not reset the timeout.
                    viewer.suspended_at.get_or_insert(now);
                    if controller == peer {
                        self.control = None;
                        release = true;
                    }
                } else if viewer.suspended_at.take().is_none() {
                    return reject;
                }
            }
            CONTROLLER => return controller as i64,
            _ => return reject,
        }
        if release {
            RELEASE
        } else {
            ACCEPT
        }
    }
}

struct Registry {
    last: u64,
    hosts: Vec<(u64, Host)>,
}

static REGISTRY: Mutex<Registry> = Mutex::new(Registry {
    last: 0,
    hosts: Vec::new(),
});

#[no_mangle]
pub extern "C" fn ob_remote_create() -> u64 {
    let Ok(mut registry) = REGISTRY.lock() else {
        return 0;
    };
    if registry.hosts.len() >= MAX_HOSTS || registry.last == u64::MAX {
        return 0;
    }
    registry.last += 1;
    let handle = registry.last;
    registry.hosts.push((handle, Host::default()));
    handle
}

#[no_mangle]
pub extern "C" fn ob_remote_destroy(handle: u64) {
    if let Ok(mut registry) = REGISTRY.lock() {
        registry.hosts.retain(|(id, _)| *id != handle);
    }
}

#[no_mangle]
pub extern "C" fn ob_remote_event(
    handle: u64,
    op: u32,
    peer: u64,
    epoch: u64,
    seq: u64,
    arg: u64,
    now_ms: u64,
) -> i64 {
    let Ok(mut registry) = REGISTRY.lock() else {
        return REJECT_RELEASE;
    };
    let Some((_, host)) = registry.hosts.iter_mut().find(|(id, _)| *id == handle) else {
        return REJECT;
    };
    host.dispatch(op, peer, epoch, seq, arg, now_ms)
}

fn admit(handle: u64, check: impl FnOnce(&mut Host) -> bool) -> i32 {
    let Ok(mut registry) = REGISTRY.lock() else {
        return -1;
    };
    let Some((_, host)) = registry.hosts.iter_mut().find(|(id, _)| *id == handle) else {
        return -1;
    };
    if check(host) {
        1
    } else {
        -1
    }
}

#[no_mangle]
pub extern "C" fn ob_remote_invitation_v1(
    handle: u64,
    id_hi: u64,
    id_lo: u64,
    bytes: u32,
    expires_ms: u64,
    now_ms: u64,
) -> i32 {
    let invitation = Envelope {
        id: (id_hi, id_lo),
        bytes,
        expires_ms,
    };
    admit(handle, |host| host.invitations.accept(invitation, now_ms))
}

#[no_mangle]
pub extern "C" fn ob_remote_begin_ice_v1(handle: u64, peer: u64, generation: u64) -> i32 {
    admit(handle, |host| {
        host.viewers
            .iter_mut()
            .find(|v| v.id == peer)
            .is_some_and(|v| v.negotiation.begin(generation))
    })
}

#[no_mangle]
pub extern "C" fn ob_remote_signal_v1(
    handle: u64,
    peer: u64,
    generation: u64,
    id_hi: u64,
    id_lo: u64,
    bytes: u32,
    candidates: u32,
    expires_ms: u64,
    now_ms: u64,
) -> i32 {
    let message = Envelope {
        id: (id_hi, id_lo),
        bytes,
        expires_ms,
    };
    admit(handle, |host| {
        host.viewers
            .iter_mut()
            .find(|v| v.id == peer)
            .is_some_and(|v| {
                v.negotiation
                    .accept(generation, message, candidates, now_ms)
            })
    })
}
