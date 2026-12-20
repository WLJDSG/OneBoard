//! The ledger owns atomicity. It must persist the result of an accepted request
//! under an idempotency key before performing external calls or releasing its lock.

const PAUSE_AT_BYTES: u64 = 800_000_000_000;
const MAX_AGE_MS: u64 = 90_000;
const UNKNOWN: i64 = -1;
const PAUSED: i64 = -2;
const DENIED: i64 = -3;

/// usage_bytes includes reported consumption and the unreported tail. held_bytes
/// includes all remaining reservations, including leases for other devices.
/// A missing or incomplete snapshot must never be replaced with zero usage.
#[no_mangle]
pub extern "C" fn ob_remote_budget_v1(
    usage_bytes: u64,
    held_bytes: u64,
    bitrate: u64,
    seconds: u32,
    now_ms: u64,
    observed_ms: u64,
    period_end_ms: u64,
    complete: u32,
) -> i64 {
    if complete != 1
        || observed_ms == 0
        || now_ms < observed_ms
        || now_ms - observed_ms > MAX_AGE_MS
        || !(60..=172_800).contains(&seconds)
        || period_end_ms.saturating_sub(now_ms) < u64::from(seconds) * 1_000
        || bitrate == 0
    {
        return UNKNOWN;
    }
    let occupied = usage_bytes.saturating_add(held_bytes);
    if occupied >= PAUSE_AT_BYTES {
        return PAUSED;
    }

    // bits / 8, scaled by 1.25; round up even at the one-byte boundary.
    let reservation = (u128::from(bitrate) * u128::from(seconds) * 5).div_ceil(32);
    if reservation >= u128::from(PAUSE_AT_BYTES - occupied) {
        return DENIED;
    }
    reservation as i64
}
