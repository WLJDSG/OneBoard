use oneboard_remote::ob_remote_budget_v1 as budget;

const NOW: u64 = 1_800_000_000_000;
const END: u64 = NOW + 1_000_000;
const LIMIT: u64 = 800_000_000_000;

#[test]
fn concurrent_requests_are_serialized_against_the_remaining_allowance() {
    let usage = 799_850_000_000;
    let reserve = |held| budget(usage, held, 6_000_000, 120, NOW, NOW, END, 1);
    let first = reserve(0);
    assert_eq!(first, 112_500_000);
    assert_eq!(reserve(first as u64), -3);
    assert_eq!(reserve(LIMIT - usage), -2);
}

#[test]
fn incomplete_stale_and_future_usage_never_allow_turn() {
    let status = |observed, end, complete| budget(0, 0, 1, 60, NOW, observed, end, complete);
    assert_eq!(status(NOW, END, 0), -1);
    assert_eq!(status(NOW, END, 2), -1);
    assert_eq!(status(NOW + 1, END, 1), -1);
    assert_eq!(status(0, END, 1), -1);
    assert_eq!(status(NOW - 90_001, END, 1), -1);
    assert_eq!(status(NOW - 90_000, END, 1), 10);
    assert_eq!(status(NOW, NOW + 59_999, 1), -1);
    assert_eq!(status(NOW, NOW + 60_000, 1), 10);
    assert_eq!(status(NOW, NOW - 1, 1), -1);
}

#[test]
fn arithmetic_fails_closed_at_thresholds_and_numeric_limits() {
    let reserve = |usage, held, bitrate, seconds| {
        budget(usage, held, bitrate, seconds, NOW, NOW, u64::MAX, 1)
    };
    assert_eq!(reserve(0, 0, 0, 120), -1);
    assert_eq!(reserve(0, 0, 1, 59), -1);
    assert_eq!(reserve(0, 0, 1, 172_801), -1);
    assert_eq!(reserve(0, 0, 1, 172_800), 27_000);
    assert_eq!(reserve(LIMIT - 11, 0, 1, 60), 10);
    assert_eq!(reserve(LIMIT - 10, 0, 1, 60), -3);
    assert_eq!(reserve(LIMIT, 0, 1, 60), -2);
    assert_eq!(reserve(u64::MAX, u64::MAX, 1, 60), -2);
    assert_eq!(reserve(0, 0, u64::MAX, 172_800), -3);
}
