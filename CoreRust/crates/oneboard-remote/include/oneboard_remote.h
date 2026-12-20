#ifndef ONEBOARD_REMOTE_H
#define ONEBOARD_REMOTE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint32_t ob_remote_abi_version(void);

/* All bytes are decimal and timestamps are Unix milliseconds. Call inside the
 * owning account's transaction. Set complete=1 only after the trusted reporter
 * verifies the period, scope and the entire account's shared metered usage.
 * Positive = bytes to reserve; -1 unknown, -2 paused, -3 admission denied. */
int64_t ob_remote_budget_v1(uint64_t usage_bytes, uint64_t held_bytes,
                            uint64_t bitrate, uint32_t seconds,
                            uint64_t now_ms, uint64_t observed_ms,
                            uint64_t period_end_ms, uint32_t complete);

#ifndef __wasm32__
/* Ephemeral OPAQUE pairing. Code = six ASCII digits, including leading zeros.
 * Pass separate buffers (1024 bytes for each message, 32 for each key).
 * Starts return local one-use handles and set out_len. Client finish returns
 * final message length; server finish returns 1. Zero means failure.
 * Every finish consumes its handle, including on error. Destroy on timeout
 * or cancellation. Never transmit a handle, PIN or key. Clear caller-owned
 * secret buffers after use. Run off the UI thread and rate-limit per invite. */
uint64_t ob_remote_pake_client_start_v1(const uint8_t *code, uint32_t code_len,
                                        uint8_t *out, uint32_t cap, uint32_t *out_len);
uint64_t ob_remote_pake_server_start_v1(const uint8_t *code, uint32_t code_len,
                                        const uint8_t *request, uint32_t request_len,
                                        uint8_t *out, uint32_t cap, uint32_t *out_len);
uint32_t ob_remote_pake_client_finish_v1(uint64_t handle, const uint8_t *response,
                                         uint32_t response_len, uint8_t *out, uint32_t cap,
                                         uint8_t *key, uint32_t key_cap);
uint32_t ob_remote_pake_server_finish_v1(uint64_t handle, const uint8_t *final_message,
                                         uint32_t final_len, uint8_t *key, uint32_t key_cap);
void ob_remote_pake_destroy_v1(uint64_t handle);

/* Host-local unattended access policy. All timestamps are Unix milliseconds.
 * mode: 0 manual (always returns 0), 1 until revoked (expires_ms == 0),
 * 2 time limited ([issued_ms, expires_ms)). Require verified == 1 for fresh
 * mutual authentication, plus a current, non-revoked device grant.
 * Bits: view=1 required, input=2, files=4. No implicit grants. Recheck before
 * use and on expiry. Input leases and file confirmations remain separate. */
uint32_t ob_remote_access_v1(uint32_t mode, uint32_t grants, uint32_t verified,
                             uint64_t now_ms, uint64_t issued_ms, uint64_t expires_ms);

/* One host-wide authority, shared by all incoming peer connections.
 * A zero handle is invalid. End the session and release keys before destroy. */
uint64_t ob_remote_create(void);
void ob_remote_destroy(uint64_t handle);

enum {
    OB_REMOTE_ALLOW_VIEW = 1, OB_REMOTE_GRANT_CONTROL = 2,
    OB_REMOTE_REVOKE_CONTROL = 3, OB_REMOTE_REMOVE_PEER = 4,
    OB_REMOTE_STOP = 5, OB_REMOTE_HEARTBEAT = 6, OB_REMOTE_INPUT = 7,
    OB_REMOTE_POLL = 8, OB_REMOTE_SUSPEND = 9, OB_REMOTE_RESUME_VIEW = 10,
    OB_REMOTE_CONTROLLER = 11
};

/* Never dispatch a peer-supplied op. The host calls local policy events only
 * after explicit approval and verifies the authenticated connection identity.
 * peer: strictly increasing host-assigned positive session ID, at most INT64_MAX.
 * now_ms: local monotonic time including sleep. Pass 0 for unused fields.
 * HEARTBEAT/INPUT: supply granted epoch and a positive increasing sequence per
 * channel. INPUT arg=0 reliable, 1 motion, 2 action. POLL at least every second.
 * GRANT_CONTROL returns a positive epoch. CONTROLLER returns peer or 0.
 * Other ops return 1 (accepted), 2 (accepted and release all pressed keys).
 * Negative = rejected, -2 additionally requires immediate release of all keys.
 * Never grant again until the local event agent has acknowledged the release. */
int64_t ob_remote_event(uint64_t handle, uint32_t op, uint64_t peer,
                        uint64_t epoch, uint64_t seq, uint64_t arg,
                        uint64_t now_ms);

enum {
    OB_REMOTE_LAN = 1, OB_REMOTE_WAN_ENABLED = 2, OB_REMOTE_APPROVED = 4,
    OB_REMOTE_IPV6 = 8, OB_REMOTE_IPV4 = 16, OB_REMOTE_DIRECT_FAILED = 32,
    OB_REMOTE_RELAY_CONSENT = 64, OB_REMOTE_BUDGET_OK = 128,
    OB_REMOTE_TURN_VERIFIED = 256
};
/* 0 blocked, 1 LAN, 2 IPv6, 3 IPv4, 4 TURN, 5 wait for approval,
 * 6 probe, 7 budget paused, 8 request TURN. */
int32_t ob_remote_route_v1(uint32_t flags);

/* Aspect-fit and center-based zoom; use swapped dimensions for the Y axis.
 * Returns -1 outside the viewport or the rendered image, otherwise [0,1]. */
double ob_remote_axis_v1(double point, double viewport, double viewport_cross,
                         double media, double media_cross, double zoom, double pan);

/* Verify the envelope version, signature, source and destination before calling.
 * IDs are two halves of a 128-bit value; times here are Unix milliseconds.
 * Admit an invite before showing the local confirmation, then allow a viewer,
 * begin a positive ICE generation and admit each message once. 1 or -1. */
int32_t ob_remote_invitation_v1(uint64_t handle, uint64_t id_hi, uint64_t id_lo,
                               uint32_t bytes, uint64_t expires_ms, uint64_t now_ms);
int32_t ob_remote_begin_ice_v1(uint64_t handle, uint64_t peer, uint64_t generation);
int32_t ob_remote_signal_v1(uint64_t handle, uint64_t peer, uint64_t generation,
                           uint64_t id_hi, uint64_t id_lo, uint32_t bytes,
                           uint32_t candidates, uint64_t expires_ms, uint64_t now_ms);

/* Packet metadata only. Validate transfer grants, IDs, final digest and
 * destination separately. Region returns 1 or -1. Writable returns 1 or 0. */
int32_t ob_remote_file_region_v1(uint64_t total, uint64_t expected_offset,
                                 uint64_t wire_offset, uint32_t payload, uint32_t header);
int32_t ob_remote_file_writable_v1(uint64_t buffered, uint32_t paused);
#endif

#ifdef __cplusplus
}
#endif
#endif
