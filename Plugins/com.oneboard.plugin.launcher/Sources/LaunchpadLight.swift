import AppKit
import QuartzCore

@MainActor
enum LaunchpadLight {
    static func apply(_ theme: String, to layer: CAGradientLayer, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        let tones: [Int]
        switch theme {
        case "dusk": tones = [0x332444, 0x101832, 0xff905a, 0xc865ac, 0x7365f7]
        case "bay": tones = [0x153c63, 0x081638, 0x1fbca6, 0x40bff5, 0x335bed]
        case "night": tones = [0x101433, 0x06091b, 0x445fd4, 0x7239c7, 0x137a9c]
        default: layer.colors = nil; return
        }
        func color(_ value: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        layer.colors = tones.prefix(2).map { color($0).cgColor }
        layer.startPoint = CGPoint(x: 0, y: 1)
        layer.endPoint = CGPoint(x: 1, y: 0)
        let paths: [[CGPoint]] = [
            [.init(x: 0.04, y: 0.32), .init(x: 0.43, y: 0.12), .init(x: 0.59, y: 0.55), .init(x: 0.18, y: 0.7)],
            [.init(x: 0.35, y: 0.95), .init(x: 0.08, y: 0.54), .init(x: 0.49, y: 0.22), .init(x: 0.78, y: 0.63)],
            [.init(x: 0.94, y: 0.64), .init(x: 0.66, y: 0.97), .init(x: 0.42, y: 0.68), .init(x: 0.85, y: 0.2)]
        ]
        for (i, points) in paths.enumerated() {
            let spot = CAGradientLayer()
            let tint = color(tones[i + 2])
            spot.type = .radial
            spot.colors = [tint.withAlphaComponent(0.84).cgColor, tint.withAlphaComponent(0.44).cgColor, tint.withAlphaComponent(0).cgColor]
            spot.startPoint = CGPoint(x: 0.5, y: 0.5)
            spot.endPoint = CGPoint(x: 1, y: 1)
            spot.bounds.size = CGSize(width: 320, height: 320)
            spot.transform = CATransform3DMakeScale(layer.bounds.width * 1.24 / 320, layer.bounds.height * 1.44 / 320, 1)
            let centers = (points + [points[0]]).map { CGPoint(x: $0.x * layer.bounds.width, y: $0.y * layer.bounds.height) }
            spot.position = centers[0]
            layer.addSublayer(spot)
            if animated {
                let motion = CAKeyframeAnimation(keyPath: "position")
                motion.values = centers.map { NSValue(point: $0) }
                motion.calculationMode = .cubic
                motion.duration = [13.0, 10.5, 15.0][i]
                motion.repeatCount = .infinity
                spot.add(motion, forKey: "drift")
            }
        }
    }
}
