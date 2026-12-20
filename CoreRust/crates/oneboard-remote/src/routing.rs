//! The adapter verifies the selected ICE candidates, session identity and
//! permissions before reporting a reachable route. A signalling timeout never
//! qualifies as a failed direct connection.

const LAN: u32 = 1;
const WAN: u32 = 2;
const APPROVED: u32 = 4;
const IPV6: u32 = 8;
const IPV4: u32 = 16;
const DIRECT_FAILED: u32 = 32;
const RELAY_CONSENT: u32 = 64;
const BUDGET_OK: u32 = 128;
const TURN_VERIFIED: u32 = 256;
const KNOWN: u32 = (TURN_VERIFIED << 1) - 1;

#[no_mangle]
pub extern "C" fn ob_remote_route_v1(flags: u32) -> i32 {
    let has = |option: u32| flags & option != 0;
    if flags & !KNOWN != 0 || !has(LAN | WAN) {
        0
    } else if !has(APPROVED) {
        5
    } else if has(LAN) {
        1
    } else if has(IPV6) {
        2
    } else if has(IPV4) {
        3
    } else if !has(DIRECT_FAILED) {
        6
    } else if !has(RELAY_CONSENT) {
        0
    } else if !has(BUDGET_OK) {
        7
    } else if !has(TURN_VERIFIED) {
        8
    } else {
        4
    }
}

/// Input coordinates, extents and pan use points on the viewer. The source
/// dimensions are pixels. Reject the letterbox instead of clamping to an edge.
#[no_mangle]
pub extern "C" fn ob_remote_axis_v1(
    point: f64,
    viewport: f64,
    viewport_cross: f64,
    media: f64,
    media_cross: f64,
    zoom: f64,
    pan: f64,
) -> f64 {
    if [viewport, viewport_cross, media, media_cross, zoom]
        .iter()
        .any(|v| !v.is_finite() || *v <= 0.0)
        || !(0.0..=viewport).contains(&point)
        || !pan.is_finite()
    {
        return -1.0;
    }

    let scale = (viewport / media).min(viewport_cross / media_cross);
    let rendered = media * scale * zoom;
    if !rendered.is_finite() || rendered <= 0.0 {
        return -1.0;
    }
    let normalized = (point - viewport * 0.5 - pan) / rendered + 0.5;
    if (0.0..=1.0).contains(&normalized) {
        normalized
    } else {
        -1.0
    }
}
