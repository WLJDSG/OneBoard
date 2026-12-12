import Foundation

public struct MouseScrollConfiguration: Codable, Equatable, Sendable {
    public static let storageKey = "mouseScrollConfiguration"
    public var enabled = false
    public var smooth = true
    public var reverse = false
    public var minimumStep = 25.0
    public var speed = 1.0
    public var duration = 0.35

    public init(enabled: Bool = false, smooth: Bool = true, reverse: Bool = false, minimumStep: Double = 25.0, speed: Double = 1.0, duration: Double = 0.35) {
        self.enabled = enabled
        self.smooth = smooth
        self.reverse = reverse
        self.minimumStep = minimumStep
        self.speed = speed
        self.duration = duration
    }

    public var validated: Self {
        var value = self
        value.minimumStep = minimumStep.isFinite ? min(100, max(1, minimumStep)) : 25
        value.speed = speed.isFinite ? min(5, max(0.1, speed)) : 1
        value.duration = duration.isFinite ? min(2, max(0.1, duration)) : 0.35
        return value
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value.validated
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(validated) { defaults.set(data, forKey: Self.storageKey) }
    }

    func distance(_ delta: Double) -> Double {
        guard delta.isFinite, delta != 0 else { return 0 }
        let value = validated
        return (delta > 0 ? 1 : -1) * (value.reverse ? -1 : 1)
            * max(abs(delta), value.minimumStep) * value.speed
    }
}

/// 按实际帧间隔指数追随累计距离；连续输入不重启曲线，反向立即清空旧动量。
struct MouseScrollAnimation {
    private var pending = 0.0
    private var fraction = 0.0
    private var lastTime: TimeInterval?
    private var finishTime = 0.0
    private var responseTime = 0.35 / 6
    var remaining: Double { pending + fraction }

    mutating func add(_ distance: Double, at time: Double, duration: Double) {
        guard distance.isFinite, distance != 0, time.isFinite else { return }
        if remaining * distance < 0 { self = Self() }
        let bounded = min(20_000, max(-20_000, remaining + distance)) - remaining
        pending += bounded
        if lastTime == nil { lastTime = time }
        let duration = duration.isFinite ? max(0.1, duration) : 0.35
        responseTime = duration / 6
        finishTime = time + duration
    }

    mutating func pause(for interval: TimeInterval) {
        guard interval.isFinite, interval > 0 else { return }
        if let lastTime { self.lastTime = lastTime + interval }
        finishTime += interval
    }

    mutating func advance(to time: Double) -> Int32 {
        guard time.isFinite, let lastTime, time >= lastTime else { return 0 }
        self.lastTime = time
        if time >= finishTime {
            let tail = Int32(remaining.rounded())
            self = Self()
            return tail
        }
        let portion = pending * (1 - exp(-(time - lastTime) / responseTime))
        pending -= portion
        fraction += portion
        // 指数尾段已不足一个像素时就结清余量，不能静止数百毫秒后
        // 再在 finishTime 补发最后一像素，造成“停住后又滑一下”。
        if abs(pending) < 1 {
            let tail = Int32(remaining.rounded())
            self = Self()
            return tail
        }
        let pixels = fraction.rounded(.towardZero)
        fraction -= pixels
        return Int32(pixels)
    }
}
