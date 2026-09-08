import Foundation

struct MouseScrollConfiguration: Codable, Equatable {
    static let storageKey = "mouseScrollConfiguration"
    var enabled = false
    var smooth = true
    var reverse = false
    var minimumStep = 25.0
    var speed = 1.0
    var duration = 0.35

    var validated: Self {
        var value = self
        value.minimumStep = minimumStep.isFinite ? min(100, max(1, minimumStep)) : 25
        value.speed = speed.isFinite ? min(5, max(0.1, speed)) : 1
        value.duration = duration.isFinite ? min(2, max(0.1, duration)) : 0.35
        return value
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value.validated
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(validated) { defaults.set(data, forKey: Self.storageKey) }
    }

    func distance(_ delta: Double) -> Double {
        guard delta.isFinite, delta != 0 else { return 0 }
        let value = validated
        return (delta > 0 ? 1 : -1) * (value.reverse ? -1 : 1)
            * max(abs(delta), value.minimumStep) * value.speed
    }
}

/// 有界缓动：累计目标距离，按实际经过时间输出差值，末帧补齐像素舍入余量。
struct MouseScrollAnimation {
    private(set) var remaining = 0.0
    private var total = 0.0
    private var emitted = 0.0
    private var started = 0.0
    private var duration = 0.35

    mutating func add(_ distance: Double, at time: Double, duration: Double) {
        guard distance.isFinite, distance != 0 else { return }
        // 反向时立即取消旧方向尾部，避免滚轮回拉仍向前滑动。
        if remaining * distance < 0 { remaining = 0 }
        total = min(20_000, max(-20_000, remaining + distance))
        remaining = total
        emitted = 0
        started = time
        self.duration = max(0.1, duration)
    }

    mutating func advance(to time: Double) -> Int32 {
        guard remaining != 0 else { return 0 }
        let progress = min(1, max(0, (time - started) / duration))
        let target = total * (1 - pow(1 - progress, 3))
        let delta = (target - emitted).rounded(.towardZero)
        emitted += delta
        remaining = total - emitted
        if progress >= 1 {
            let tail = remaining.rounded()
            remaining = 0
            return Int32(delta + tail)
        }
        return Int32(delta)
    }
}
