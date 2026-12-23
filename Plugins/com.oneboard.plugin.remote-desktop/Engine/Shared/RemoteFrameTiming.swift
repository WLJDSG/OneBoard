import Foundation

/// Per-attempt monotonic timing for diagnosing first-frame latency on a single device.
/// Never computes deltas across devices and carries no network, identity or user content.
struct RemoteFrameTiming: Equatable {
    enum Milestone: String, Equatable {
        case initiated
        case approved
        case connected
        case firstFrameDecoded
        case firstFrameDisplayed
        case pickerCompleted
        case firstCapturedFrame
        case firstEncodedFrame
    }

    private(set) var attemptID: UInt64 = 0
    private(set) var isHosting = false
    private(set) var cancelled = false
    private(set) var disconnectedBeforeFirstFrame = false
    private var marks: [Milestone: ContinuousClock.Instant] = [:]

    mutating func begin(attemptID: UInt64, hosting: Bool, at instant: ContinuousClock.Instant = .now) {
        self.attemptID = attemptID
        self.isHosting = hosting
        self.cancelled = false
        self.disconnectedBeforeFirstFrame = false
        self.marks = [:]
        if !hosting {
            marks[.initiated] = instant
        }
    }

    @discardableResult
    mutating func mark(_ milestone: Milestone,
                       attemptID expectedAttempt: UInt64,
                       at instant: ContinuousClock.Instant = .now) -> Bool {
        guard attemptID != 0, expectedAttempt == attemptID, !cancelled else { return false }
        guard marks[milestone] == nil else { return false }
        marks[milestone] = instant
        return true
    }

    mutating func cancel(attemptID expectedAttempt: UInt64) {
        guard attemptID != 0, expectedAttempt == attemptID else { return }
        cancelled = true
    }

    mutating func disconnect(attemptID expectedAttempt: UInt64, at instant: ContinuousClock.Instant = .now) {
        guard attemptID != 0, expectedAttempt == attemptID, !cancelled else { return }
        let completed = isHosting ? (marks[.firstEncodedFrame] != nil) : (marks[.firstFrameDisplayed] != nil)
        if !completed {
            disconnectedBeforeFirstFrame = true
        }
        cancelled = true
    }

    func instant(for milestone: Milestone) -> ContinuousClock.Instant? {
        marks[milestone]
    }

    func elapsedMs(from start: Milestone, to end: Milestone) -> Double? {
        guard let t0 = marks[start], let t1 = marks[end] else { return nil }
        let duration = t0.duration(to: t1)
        let components = duration.components
        let ms = Double(components.seconds) * 1_000.0 + Double(components.attoseconds) / 1e15
        return ms >= 0 ? ms : nil
    }

    #if DEBUG || REMOTE_POLICY_TESTS || ONEBOARD_REMOTE_UI_TESTS
    func diagnosticSummary() -> String {
        var parts: [String] = ["attempt=\(attemptID)", isHosting ? "role=host" : "role=viewer"]
        let pairs: [(Milestone, Milestone, String)] = isHosting
            ? [(.pickerCompleted, .firstCapturedFrame, "pick_to_cap"),
               (.firstCapturedFrame, .firstEncodedFrame, "cap_to_enc")]
            : [(.initiated, .approved, "init_to_app"),
               (.approved, .connected, "app_to_conn"),
               (.connected, .firstFrameDecoded, "conn_to_dec"),
               (.firstFrameDecoded, .firstFrameDisplayed, "dec_to_disp"),
               (.initiated, .firstFrameDisplayed, "total")]
        for (start, end, label) in pairs {
            if let ms = elapsedMs(from: start, to: end) {
                parts.append(String(format: "%@=%.1fms", label, ms))
            }
        }
        if disconnectedBeforeFirstFrame {
            parts.append("disconnected_before_first_frame=true")
        }
        return parts.joined(separator: " ")
    }
    #endif
}
