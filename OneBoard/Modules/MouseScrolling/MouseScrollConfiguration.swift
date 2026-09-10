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
    private struct Impulse {
        let distance: Double
        let started: Double
        let duration: Double
    }
    private(set) var remaining = 0.0
    private var impulses: [Impulse] = []
    private var emitted = 0.0

    mutating func add(_ distance: Double, at time: Double, duration: Double) {
        guard distance.isFinite, distance != 0, time.isFinite else { return }
        // 每个刻度保持自己的时间起点；后来的刻度不能推迟已经在输出的缓动。
        if remaining * distance < 0 { self = Self() }
        let bounded = min(20_000, max(-20_000, remaining + distance)) - remaining
        guard bounded != 0 else { return }
        impulses.append(Impulse(distance: bounded, started: time,
                                duration: duration.isFinite ? max(0.1, duration) : 0.35))
        remaining += bounded
    }

    mutating func advance(to time: Double) -> Int32 {
        guard remaining != 0, time.isFinite else { return 0 }
        var target = 0.0
        var completed = 0.0
        for impulse in impulses {
            let progress = time >= impulse.started + impulse.duration ? 1 : max(0, (time - impulse.started) / impulse.duration)
            target += impulse.distance * (1 - pow(1 - progress, 3))
            if progress >= 1 { completed += impulse.distance }
        }
        let delta = (target - emitted).rounded(.towardZero)
        emitted += delta
        remaining -= delta
        impulses.removeAll { time >= $0.started + $0.duration }
        // 去掉已经结束的刻度，但保留尚未凑足一个像素的累计余量。
        emitted -= completed
        if impulses.isEmpty {
            let tail = remaining.rounded()
            self = Self()
            return Int32(delta + tail)
        }
        return Int32(delta)
    }
}
