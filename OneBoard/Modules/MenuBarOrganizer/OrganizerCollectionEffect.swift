import AppKit
import QuartzCore

/// 图标本身分成少量碎片轻散淡出；固定窗口，不缩放窗口边框、不绘制额外圆圈。
@MainActor
enum OrganizerCollectionEffect {
    static let duration: CFTimeInterval = 0.26

    static func show(image: NSImage, at point: CGPoint) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let rect = CGRect(x: point.x - 32, y: point.y - 32, width: 64, height: 64)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .popUpMenu
        window.animationBehavior = .none
        let view = NSView(frame: CGRect(origin: .zero, size: rect.size))
        view.wantsLayer = true
        window.contentView = view
        let resolved = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { bounds in
            image.draw(in: bounds)
            if image.isTemplate {
                NSColor.labelColor.setFill()
                bounds.fill(using: .sourceIn)
            }
            return true
        }
        guard let pixels = resolved.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        for row in 0..<4 {
            for column in 0..<4 {
                let tile = CALayer()
                tile.frame = CGRect(x: 20 + column * 6, y: 20 + row * 6, width: 6, height: 6)
                tile.contents = pixels
                tile.contentsRect = CGRect(x: CGFloat(column) / 4, y: CGFloat(3 - row) / 4, width: 0.25, height: 0.25)
                tile.contentsGravity = .resize
                view.layer?.addSublayer(tile)
                let offset = CGPoint(x: (CGFloat(column) - 1.5) * 5, y: (CGFloat(row) - 1.5) * 5 - 2)
                let travel = CABasicAnimation(keyPath: "transform.translation")
                travel.fromValue = NSValue(point: .zero)
                travel.toValue = NSValue(point: offset)
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [1, 0.75, 0]
                fade.keyTimes = [0, 0.25, 1]
                let group = CAAnimationGroup()
                group.animations = [travel, fade]
                group.duration = duration
                group.timingFunction = CAMediaTimingFunction(controlPoints: 0.05, 0.7, 0.1, 1)
                group.fillMode = .forwards
                group.isRemovedOnCompletion = false
                tile.add(group, forKey: "collect")
            }
        }
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { window.orderOut(nil) }
    }
}
