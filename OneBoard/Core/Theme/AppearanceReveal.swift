import AppKit
import QuartzCore

/// 保留旧外观快照，用扩大的透明圆孔露出新外观，避免窗口先闪换颜色。
@MainActor
public enum AppearanceReveal {
    private static var overlay: NSWindow?
    private static var warmedUp = false

    public static func warmUp() {
        guard !warmedUp else { return }
        warmedUp = true
        _ = NSAppearance(named: .aqua)
        _ = NSAppearance(named: .darkAqua)
    }

    private static func dismiss() {
        guard let overlay else { return }
        overlay.parent?.removeChildWindow(overlay)
        overlay.orderOut(nil)
        self.overlay = nil
    }

    public static func perform(in targetWindow: NSWindow? = nil, origin: NSPoint = NSEvent.mouseLocation, change: () -> Void) {
        let window = targetWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
        let content = window?.contentView
        let bounds = content?.bounds ?? .zero
        let width = max(1, Int(bounds.width.rounded()))
        let height = max(1, Int(bounds.height.rounded()))
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window, let content,
              bounds.width > 0, bounds.height > 0,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            dismiss()
            change()
            return
        }
        dismiss()
        content.cacheDisplay(in: bounds, to: bitmap)
        guard let image = bitmap.cgImage else { change(); return }
        let cover = NSView(frame: content.bounds)
        cover.layer = CALayer()
        cover.wantsLayer = true
        cover.autoresizingMask = [.width, .height]
        // 只动画圆孔路径，禁用图像及遮罩的隐式渐变。
        cover.layer?.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "mask": NSNull()]
        cover.layer?.contents = image
        cover.layer?.contentsGravity = .resize
        // 独立子窗口承载旧快照，不能向 NSHostingView 添加非 SwiftUI 管理的子视图。
        let screenRect = window.convertToScreen(content.convert(content.bounds, to: nil))
        let curtain = NSWindow(contentRect: screenRect, styleMask: .borderless, backing: .buffered, defer: false)
        curtain.isReleasedWhenClosed = false
        curtain.isOpaque = false
        curtain.backgroundColor = .clear
        curtain.hasShadow = false
        curtain.ignoresMouseEvents = true
        curtain.contentView = cover
        window.addChildWindow(curtain, ordered: .above)
        curtain.orderFront(nil)
        overlay = curtain
        let location = CGPoint(x: origin.x - screenRect.minX, y: origin.y - screenRect.minY)
        let center = CGPoint(x: min(max(location.x, 0), cover.bounds.width),
                             y: min(max(location.y, 0), cover.bounds.height))
        let radius = hypot(max(center.x, cover.bounds.width - center.x),
                           max(center.y, cover.bounds.height - center.y)) + 2
        let mask = CAShapeLayer()
        mask.frame = cover.bounds
        mask.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        mask.fillRule = .evenOdd
        func hole(_ radius: CGFloat) -> CGPath {
            let path = CGMutablePath()
            path.addRect(cover.bounds)
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                      width: radius * 2, height: radius * 2))
            return path
        }
        let start = hole(0.01), end = hole(radius)
        mask.path = start
        cover.layer?.mask = mask
        change()
        // 下一轮主队列提交 SwiftUI 的外观更新，不用固定计时器延迟点击反馈。
        DispatchQueue.main.async {
            guard overlay === curtain else { return }
            content.layoutSubtreeIfNeeded()
            let animation = CABasicAnimation(keyPath: "path")
            animation.fromValue = start
            animation.toValue = end
            animation.duration = 0.28
            animation.beginTime = mask.convertTime(CACurrentMediaTime(), from: nil)
            animation.isRemovedOnCompletion = false
            animation.fillMode = .forwards
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0, 0.2, 1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.path = end
            mask.add(animation, forKey: "appearanceReveal")
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + animation.duration) {
                if overlay === curtain { dismiss() }
            }
        }
    }
}
