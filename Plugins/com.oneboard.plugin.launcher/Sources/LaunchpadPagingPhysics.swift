import CoreGraphics
import Foundation

/// 启动台水平翻页物理引擎：80ms 速度采样、非线性橡皮筋阻尼与速度感知翻页决策。
struct LaunchpadPagingPhysics: Sendable {
    struct Sample: Equatable, Sendable {
        let time: TimeInterval
        let deltaX: CGFloat
    }

    struct SettleDecision: Equatable, Sendable {
        let targetPage: Int
        let initialVelocity: Double
    }

    private(set) var samples: [Sample] = []
    private let windowDuration: TimeInterval = 0.08

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    mutating func recordScroll(deltaX: CGFloat, timestamp: TimeInterval) {
        samples.append(Sample(time: timestamp, deltaX: deltaX))
        let cutoff = timestamp - windowDuration
        samples.removeAll { $0.time < cutoff }
    }

    func currentVelocity(at timestamp: TimeInterval) -> CGFloat {
        let cutoff = timestamp - windowDuration
        let recent = samples.filter { $0.time >= cutoff }
        guard let first = recent.first else { return 0 }
        let totalDelta = recent.reduce(CGFloat(0)) { $0 + $1.deltaX }
        let span = max(0.016, timestamp - first.time)
        let rawVelocity = totalDelta / CGFloat(span)
        return min(4000, max(-4000, rawVelocity))
    }

    static func rubberBand(
        rawOffset: CGFloat,
        pageWidth: CGFloat,
        isAtLeadingEdge: Bool,
        isAtTrailingEdge: Bool
    ) -> CGFloat {
        let shouldClamp = (isAtLeadingEdge && rawOffset > 0) || (isAtTrailingEdge && rawOffset < 0)
        guard shouldClamp else { return rawOffset }
        let distance = abs(rawOffset)
        let dimension = max(200, pageWidth * 0.55)
        let damped = (distance * dimension) / (distance + dimension)
        return rawOffset >= 0 ? damped : -damped
    }

    static func resolveSettle(
        currentPage: Int,
        pageCount: Int,
        offsetX: CGFloat,
        velocityX: CGFloat,
        pageWidth: CGFloat
    ) -> SettleDecision {
        let safePageCount = max(1, pageCount)
        let safeCurrent = min(max(0, currentPage), safePageCount - 1)
        let safeWidth = max(1, pageWidth)

        let projected = offsetX + velocityX * 0.14
        let distanceThreshold = max(90, safeWidth * 0.28)
        let velocityThreshold: CGFloat = 420

        let targetPage: Int
        if (projected < -distanceThreshold || (velocityX < -velocityThreshold && offsetX < -12)),
           safeCurrent < safePageCount - 1 {
            targetPage = safeCurrent + 1
        } else if (projected > distanceThreshold || (velocityX > velocityThreshold && offsetX > 12)),
                  safeCurrent > 0 {
            targetPage = safeCurrent - 1
        } else {
            targetPage = safeCurrent
        }

        let normalizedVelocity: Double
        if targetPage > safeCurrent {
            let travel = max(1, safeWidth + offsetX)
            normalizedVelocity = Double((-velocityX) / travel)
        } else if targetPage < safeCurrent {
            let travel = max(1, safeWidth - offsetX)
            normalizedVelocity = Double(velocityX / travel)
        } else if abs(offsetX) > 1 {
            let snapDirection: CGFloat = offsetX < 0 ? 1 : -1
            normalizedVelocity = Double((velocityX * snapDirection) / abs(offsetX))
        } else {
            normalizedVelocity = 0
        }

        let clampedVelocity = min(12.0, max(-12.0, normalizedVelocity))
        return SettleDecision(targetPage: targetPage, initialVelocity: clampedVelocity)
    }
}

/// 没有 phase 的普通滚轮按格翻页，平滑鼠标短时间内的像素增量合并处理。
struct LaunchpadWheelAccumulator {
    private var sum: CGFloat = 0
    private var last: TimeInterval = -.infinity

    mutating func consume(dx: CGFloat, dy: CGFloat, precise: Bool, now: TimeInterval) -> CGFloat? {
        let delta = abs(dx) >= abs(dy) ? dx : dy
        guard delta != 0 else { return nil }
        if now - last > 0.18 || sum.sign != delta.sign { sum = 0 }
        last = now
        sum += delta
        guard !precise || abs(sum) >= 16 else { return nil }
        defer { sum = 0 }
        return sum
    }
}
