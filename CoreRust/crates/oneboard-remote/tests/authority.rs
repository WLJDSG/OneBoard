//! Exercise the exported ABI; no browser, account or network is required.
#![cfg(not(target_arch = "wasm32"))]

use oneboard_remote::*;

struct Host(u64);

impl Host {
    fn new() -> Self {
        let handle = ob_remote_create();
        assert_ne!(handle, 0);
        Self(handle)
    }

    fn send(&self, op: u32, peer: u64, ms: u64) -> i64 {
        ob_remote_event(self.0, op, peer, 0, 0, 0, ms)
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        ob_remote_destroy(self.0);
    }
}

#[test]
fn unattended_access_never_infers_permissions() {
    for grants in 0..=16 {
        let expected = if matches!(grants, 1 | 3 | 5 | 7 | 11 | 15) {
            grants
        } else {
            0
        };
        assert_eq!(ob_remote_access_v1(0, grants, 1, 10, 10, 0), 0);
        assert_eq!(ob_remote_access_v1(1, grants, 1, 10, 10, 0), expected);
        assert_eq!(ob_remote_access_v1(2, grants, 1, 10, 10, 11), expected);
        assert_eq!(ob_remote_access_v1(3, grants, 1, 10, 10, 11), 0);
    }
    for verified in [0, 2, u32::MAX] {
        assert_eq!(ob_remote_access_v1(1, 7, verified, 11, 10, 0), 0);
        assert_eq!(ob_remote_access_v1(2, 7, verified, 11, 10, 12), 0);
    }
}

#[test]
fn unattended_access_rejects_bad_dates_and_expires_at_the_boundary() {
    assert_eq!(ob_remote_access_v1(1, 3, 1, 20, 0, 0), 0);
    assert_eq!(ob_remote_access_v1(1, 3, 1, 20, 21, 0), 0);
    assert_eq!(ob_remote_access_v1(1, 3, 1, 20, 19, 21), 0);
    assert_eq!(ob_remote_access_v1(2, 7, 1, 20, 19, 0), 0);
    assert_eq!(ob_remote_access_v1(2, 7, 1, 20, 21, 22), 0);
    assert_eq!(ob_remote_access_v1(2, 7, 1, 20, 19, 21), 7);
    assert_eq!(ob_remote_access_v1(2, 7, 1, 21, 19, 21), 0);
    assert_eq!(ob_remote_access_v1(2, 7, 1, u64::MAX, 19, 21), 0);
}

#[test]
fn controller_cannot_be_inherited_or_replayed() {
    let h = Host::new();
    assert_eq!(ob_remote_abi_version(), 1);
    assert_eq!(h.send(2, 1, 1), -1);
    assert_eq!(h.send(1, 1, 2), 1);
    assert_eq!(h.send(1, 2, 2), 1);
    assert_eq!(h.send(2, 1, 2), 1);
    assert_eq!(h.send(2, 2, 2), -1);
    assert_eq!(h.send(11, 0, 2), 1);
    let input = |peer, epoch, seq, channel| ob_remote_event(h.0, 7, peer, epoch, seq, channel, 3);
    assert_eq!(input(1, 1, 1, 0), 1);
    assert_eq!(input(1, 1, 1, 0), -1);
    assert_eq!(input(1, 1, 1, 1), 1);
    assert_eq!(input(1, 1, 1, 2), 1);
    assert_eq!(input(1, 1, 2, u64::MAX), -1);
    assert_eq!(input(2, 1, 2, 0), -1);
    assert_eq!(h.send(3, 0, 3), 2);
    assert_eq!(h.send(2, 2, 3), 2);
    assert_eq!(input(1, 1, 3, 0), -1);
    assert_eq!(input(2, 1, 3, 0), -1);
    assert_eq!(input(2, 2, 1, 0), 1);
    assert_eq!(h.send(4, 1, 4), 1);
    assert_eq!(h.send(11, 0, 4), 2);
    assert_eq!(h.send(4, 2, 4), 2);
    assert_eq!(h.send(1, 2, 4), -1);
}

#[test]
fn heartbeat_replay_and_ordinary_input_never_extend_control() {
    let h = Host::new();
    assert_eq!(h.send(1, 1, 0), 1);
    assert_eq!(h.send(2, 1, 0), 1);
    assert_eq!(ob_remote_event(h.0, 6, 1, 1, 1, 0, 2_000), 1);
    assert_eq!(ob_remote_event(h.0, 6, 1, 1, 1, 0, 5_000), -1);
    assert_eq!(ob_remote_event(h.0, 7, 1, 1, 1, 0, 7_999), 1);
    assert_eq!(ob_remote_event(h.0, 7, 1, 1, 2, 0, 8_000), -2);
    assert_eq!(h.send(11, 0, 8_001), 0);
    assert_eq!(h.send(2, 1, 8_002), 2);
    assert_eq!(h.send(8, 0, 14_002), 2);
    assert_eq!(h.send(8, 0, 14_003), 1);
}

#[test]
fn disconnects_stop_input_and_only_restore_viewing() {
    let h = Host::new();
    for id in 1..=3 {
        assert_eq!(h.send(1, id, 0), 1);
    }
    assert_eq!(h.send(1, 4, 0), -1);
    assert_eq!(h.send(2, 1, 0), 1);
    assert_eq!(h.send(9, 1, 1), 2);
    assert_eq!(h.send(2, 1, 2), -1);
    assert_eq!(h.send(10, 1, 30_000), 1);
    assert_eq!(h.send(11, 0, 30_000), 0);
    assert_eq!(h.send(9, 1, 30_001), 1);
    assert_eq!(h.send(9, 1, 50_000), 1);
    assert_eq!(h.send(10, 1, 60_001), -1);
    assert_eq!(h.send(1, 4, 60_001), 1);
    assert_eq!(h.send(5, 0, 60_002), 2);
    assert_eq!(h.send(2, 4, 60_003), -1);
}

#[test]
fn invalid_clock_and_destroyed_handles_fail_closed() {
    let h = Host::new();
    assert_eq!(h.send(1, 5, 2), 1);
    assert_eq!(h.send(2, 5, 2), 1);
    assert_eq!(h.send(8, 0, 1), -2);
    assert_eq!(h.send(2, 5, 3), -1);
    ob_remote_destroy(h.0);
    assert_eq!(h.send(1, 10, 4), -1);
    assert_ne!(h.0, Host::new().0);
}

#[test]
fn invitations_and_ice_messages_are_bounded_and_deduplicated() {
    let h = Host::new();
    let invitation = |id, expiry, now| ob_remote_invitation_v1(h.0, 1, id, 128, expiry, now);
    assert_eq!(invitation(1, 90_002, 1), -1);
    for i in 1..=128 {
        assert_eq!(invitation(i, 90_001, 1), 1);
    }
    assert_eq!(invitation(1, 90_001, 2), -1);
    assert_eq!(invitation(129, 90_001, 2), -1);
    assert_eq!(invitation(1, 90_001, 90_001), -1);
    assert_eq!(invitation(129, 90_300, 90_001), 1);
    let signal = |generation, id, bytes, candidates| {
        ob_remote_signal_v1(h.0, 1, generation, 1, id, bytes, candidates, 100, 10)
    };
    assert_eq!(ob_remote_begin_ice_v1(h.0, 1, 1), -1);
    assert_eq!(h.send(1, 1, 0), 1);
    assert_eq!(ob_remote_begin_ice_v1(h.0, 1, 1), 1);
    assert_eq!(signal(1, 1, 65_537, 0), -1);
    assert_eq!(signal(1, 1, 65_536, 64), 1);
    assert_eq!(signal(1, 1, 128, 0), -1);
    assert_eq!(signal(1, 2, 128, 1), -1);
    assert_eq!(signal(1, 3, 128, 0), -1);
    assert_eq!(ob_remote_begin_ice_v1(h.0, 1, 1), -1);
    assert_eq!(ob_remote_begin_ice_v1(h.0, 1, 2), 1);
    assert_eq!(signal(1, 4, 128, 0), -1);
    assert_eq!(signal(2, 5, 128, 1), 1);
    assert_eq!(h.send(9, 1, 2), 1);
    assert_eq!(signal(2, 6, 128, 1), -1);
}

#[test]
fn routing_never_spends_on_a_signalling_failure() {
    let r = ob_remote_route_v1;
    assert_eq!(r(0), 0);
    assert_eq!(r(1 | 4), 1);
    assert_eq!(r(4 | 8), 0);
    assert_eq!(r(2 | 32 | 64 | 128 | 256), 5);
    let wan = 2 | 4;
    assert_eq!(r(wan), 6);
    assert_eq!(r(wan | 32), 0);
    assert_eq!(r(wan | 32 | 64), 7);
    assert_eq!(r(wan | 32 | 64 | 128), 8);
    let relayed = wan | 32 | 64 | 128 | 256;
    assert_eq!(r(relayed), 4);
    assert_eq!(r(relayed | 16), 3);
    assert_eq!(r(relayed | 8 | 16), 2);
    assert_eq!(r(relayed | 512), 0);
}

#[test]
fn aspect_fit_respects_letterbox_zoom_pan_and_invalid_input() {
    let y = |v, z, pan| ob_remote_axis_v1(v, 200.0, 200.0, 100.0, 200.0, z, pan);
    assert_eq!(y(0.0, 1.0, 0.0), -1.0);
    assert_eq!(y(50.0, 1.0, 0.0), 0.0);
    assert_eq!(y(150.0, 1.0, 0.0), 1.0);
    assert_eq!(y(100.0, 2.0, 50.0), 0.25);
    assert_eq!(y(201.0, 2.0, 50.0), -1.0);
    assert_eq!(y(f64::NAN, 1.0, 0.0), -1.0);
    assert_eq!(y(100.0, 0.0, 0.0), -1.0);
}

#[test]
fn file_limits_reject_gaps_overlaps_overflows_and_large_frames() {
    let packet = ob_remote_file_region_v1;
    assert_eq!(packet(16_320, 0, 0, 16_320, 64), 1);
    assert_eq!(packet(16_320, 0, 0, 16_320, 65), -1);
    assert_eq!(packet(128, 64, 63, 32, 16), -1);
    assert_eq!(packet(128, 32, 64, 32, 16), -1);
    assert_eq!(packet(128, u64::MAX, u64::MAX, 1, 1), -1);
    assert_eq!(packet(201 * 1024 * 1024, 0, 0, 1, 1), -1);
    let writable = ob_remote_file_writable_v1;
    assert_eq!(writable(512 * 1024, 0), 0);
    assert_eq!(writable(256 * 1024, 1), 0);
    assert_eq!(writable(128 * 1024, 1), 1);
}
