//! Authenticated message metadata only. Do not retain SDP, addresses, input
//! contents or file buffers in the authority.

const MAX_SIGNAL_BYTES: u32 = 64 * 1024;
const MAX_LIVE_MESSAGES: usize = 128;
const MAX_GENERATION_BYTES: u32 = 1024 * 1024;
const MAX_CANDIDATES: u32 = 64;
const MAX_TTL_MS: u64 = 90_000;
const MAX_FILE_BYTES: u64 = 200 * 1024 * 1024;
const MAX_PACKET_BYTES: u32 = 16 * 1024;

#[derive(Clone, Copy)]
pub(super) struct Envelope {
    pub id: (u64, u64),
    pub bytes: u32,
    pub expires_ms: u64,
}

impl Envelope {
    fn valid(self, now: u64) -> bool {
        self.id != (0, 0)
            && (1..=MAX_SIGNAL_BYTES).contains(&self.bytes)
            && (1..=MAX_TTL_MS).contains(&self.expires_ms.saturating_sub(now))
    }
}

/// Keep tombstones through the authenticated invitation's expiration even if
/// the user declines or an alternate signalling channel receives it later.
#[derive(Default)]
pub(super) struct Invitations {
    last_time: u64,
    entries: Vec<Envelope>,
}

impl Invitations {
    pub(super) fn accept(&mut self, message: Envelope, now: u64) -> bool {
        if now < self.last_time || !message.valid(now) {
            return false;
        }
        self.last_time = now;
        self.entries.retain(|e| e.expires_ms > now);
        if self.entries.len() >= MAX_LIVE_MESSAGES
            || self.entries.iter().any(|e| e.id == message.id)
        {
            return false;
        }
        self.entries.push(message);
        true
    }
}

#[derive(Default)]
pub(super) struct Negotiation {
    generation: u64,
    closed: bool,
    bytes: u32,
    candidates: u32,
    seen: Vec<(u64, u64)>,
}

impl Negotiation {
    pub(super) fn begin(&mut self, generation: u64) -> bool {
        if generation <= self.generation {
            return false;
        }
        *self = Self {
            generation,
            ..Self::default()
        };
        true
    }

    pub(super) fn close(&mut self) {
        self.closed = true;
        self.seen.clear();
    }

    pub(super) fn accept(
        &mut self,
        generation: u64,
        message: Envelope,
        candidates: u32,
        now: u64,
    ) -> bool {
        if self.closed
            || generation == 0
            || generation != self.generation
            || !message.valid(now)
            || self.seen.contains(&message.id)
        {
            return false;
        }
        if self.seen.len() >= MAX_LIVE_MESSAGES
            || candidates > MAX_CANDIDATES - self.candidates
            || message.bytes > MAX_GENERATION_BYTES - self.bytes
        {
            self.close();
            return false;
        }
        self.seen.push(message.id);
        self.bytes += message.bytes;
        self.candidates += candidates;
        true
    }
}

/// The transfer ID, lease, safe destination and digest are checked separately.
/// Never accept gaps, overlapping writes, truncating casts or wrapped offsets.
#[no_mangle]
pub extern "C" fn ob_remote_file_region_v1(
    total: u64,
    expected_offset: u64,
    wire_offset: u64,
    payload: u32,
    header: u32,
) -> i32 {
    if total > MAX_FILE_BYTES
        || wire_offset != expected_offset
        || payload == 0
        || header == 0
        || header.saturating_add(payload) > MAX_PACKET_BYTES
        || u64::from(payload) > total.saturating_sub(wire_offset)
    {
        return -1;
    }
    1
}

/// Pause above the high watermark and resume at the low watermark, avoiding
/// repeated enqueues while a slow DataChannel drains.
#[no_mangle]
pub extern "C" fn ob_remote_file_writable_v1(buffered: u64, paused: u32) -> i32 {
    match paused {
        0 => i32::from(buffered < 512 * 1024),
        1 => i32::from(buffered <= 128 * 1024),
        _ => 0,
    }
}
