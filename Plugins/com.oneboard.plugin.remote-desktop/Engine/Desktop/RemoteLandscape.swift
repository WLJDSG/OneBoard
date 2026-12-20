import SwiftUI

/// 远程演示文稿的虚构素材。固定种子使切页、移动光标和离屏导出时的倒影保持一致。
@MainActor
struct RemoteLandscape: View {
    let variant: Int

    var body: some View {
        Canvas { context, size in
            let scale = max(size.width / 960, size.height / 540)
            context.translateBy(x: (size.width - 960 * scale) / 2, y: (size.height - 540 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            LakePoster(style: (0...3).contains(variant) ? variant : 0, small: scale < 0.25)
                .draw(in: context)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct LakePoster {
    let style: Int
    let small: Bool

    private typealias Point = (x: CGFloat, y: CGFloat)
    private struct Palette {
        let sky: [Int]
        let water: [Int]
        let hills: [Int]
        let light: Int
        let sun: CGPoint
        let radius: CGFloat
    }

    private static let palettes = [
        Palette(sky: [0x7B7EA2, 0xF1988D, 0xFFE1A9], water: [0xFFD4A1, 0x7FA6AF, 0x28506B],
                hills: [0xB17D84, 0x7F7087, 0x43647B, 0x27526A, 0x12394C, 0x0A2534],
                light: 0xFFF2BE, sun: CGPoint(x: 695, y: 178), radius: 50),
        Palette(sky: [0x588CC0, 0x9ED8EF, 0xF8F3EB], water: [0xC4EAF2, 0x64B4CF, 0x1B507A],
                hills: [0x7199C2, 0x5C87B5, 0x37689A, 0x285585, 0x17385C, 0x0B223B],
                light: 0xF7FEFF, sun: CGPoint(x: 562, y: 155), radius: 29),
        Palette(sky: [0x8DBCB6, 0xF0DF9C, 0xFFEDBB], water: [0xFFECB6, 0x70B4A3, 0x245F62],
                hills: [0xA3B67D, 0x6C9B75, 0x387E70, 0x245E58, 0x134840, 0x0A2D32],
                light: 0xFFF9CF, sun: CGPoint(x: 771, y: 158), radius: 41),
        Palette(sky: [0x121C43, 0x484D9A, 0xEB98A8], water: [0xE1A7C9, 0x5767AE, 0x171F52],
                hills: [0x67609A, 0x474989, 0x2B3970, 0x202955, 0x141E44, 0x090F27],
                light: 0xFFFAEB, sun: CGPoint(x: 739, y: 105), radius: 28),
    ]

    private var palette: Palette { Self.palettes[style] }

    private func color(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    private func wash(_ colors: [Color], from: CGFloat, to: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to))
    }

    private func noise(_ index: Int) -> CGFloat {
        let value = sin(CGFloat(index + 71 * style) * 47.123) * 13751.123
        return value - floor(value)
    }

    func draw(in canvas: GraphicsContext) {
        let p = palette
        let light = color(p.light)
        let frame = Path(CGRect(x: 0, y: 0, width: 960, height: 540))
        canvas.fill(frame, with: wash(p.sky.map(color), from: 0, to: 312))
        canvas.fill(frame, with: .radialGradient(
            Gradient(colors: [light.opacity(0.43), light.opacity(0.17), .clear]),
            center: p.sun, startRadius: p.radius, endRadius: style == 3 ? 148 : 295
        ))
        let disc = CGRect(x: p.sun.x - p.radius, y: p.sun.y - p.radius, width: p.radius * 2, height: p.radius * 2)
        canvas.fill(Path(ellipseIn: disc), with: .color(light))
        skyDetails(canvas)

        canvas.fill(Path(CGRect(x: 0, y: 318, width: 960, height: 222)),
                    with: wash(p.water.map(color), from: 318, to: 535))
        mountains(canvas)
        ripples(canvas)
        if style == 0 || style == 3 { sailboat(canvas) }
        forest(canvas)

        // 左边留给演示文稿标题，斜向渐隐到湖心。
        canvas.fill(frame, with: .linearGradient(
            Gradient(colors: [color(p.hills[5]).opacity(0.78), .clear]),
            startPoint: CGPoint(x: 34, y: 320), endPoint: CGPoint(x: 539, y: 198)
        ))
    }

    private func skyDetails(_ canvas: GraphicsContext) {
        if style == 3 {
            var stars = Path()
            for i in 0..<(small ? 40 : 175) {
                let r = noise(i) * 1.4 + 0.5
                stars.addEllipse(in: CGRect(x: noise(i + 200) * 960, y: noise(i + 400) * 184, width: r, height: r))
            }
            canvas.fill(stars, with: .color(.white.opacity(0.7)))
            return
        }

        // 长云随山谷向内收束。
        for i in 0..<16 {
            let x = i.isMultiple(of: 2) ? 185 + noise(i) * 236 : 704 + noise(i) * 172
            let y = 48 + noise(i + 20) * 156
            let w = 87 + noise(i + 40) * 187
            let h = 2 + noise(i + 60) * 8
            var cloud = Path()
            cloud.move(to: CGPoint(x: x - w / 3, y: y + h))
            cloud.addCurve(to: CGPoint(x: x + w, y: y - h),
                           control1: CGPoint(x: x + w / 4, y: y + h / 2),
                           control2: CGPoint(x: x + w / 3, y: y - 2 * h))
            cloud.addQuadCurve(to: CGPoint(x: x - w / 3, y: y + h), control: CGPoint(x: x + w / 3, y: y + h))
            canvas.fill(cloud, with: .color(color(palette.light).opacity(0.13 + Double(noise(i)) * 0.22)))
        }

        let birds: [(CGFloat, CGFloat, CGFloat)] = [(536, 149, 12), (574, 141, 8), (508, 170, 7), (552, 169, 5)]
        for (x, y, span) in birds {
            var bird = Path()
            bird.move(to: CGPoint(x: x - span, y: y - 4))
            bird.addQuadCurve(to: CGPoint(x: x, y: y + 1), control: CGPoint(x: x - 2, y: y - 5))
            bird.addQuadCurve(to: CGPoint(x: x + span, y: y - 6), control: CGPoint(x: x + 3, y: y - 6))
            canvas.stroke(bird, with: .color(color(palette.hills[4]).opacity(0.8)), lineWidth: span * 0.16)
        }
    }

    private func mountains(_ canvas: GraphicsContext) {
        let skyLine: [Point]
        switch style {
        case 1:
            skyLine = [(0, 115), (272, 171), (435, 231), (540, 254), (648, 165), (665, 172), (746, 78),
                       (775, 127), (795, 121), (860, 186), (915, 145), (960, 157)]
        case 2:
            skyLine = [(0, 103), (180, 146), (303, 159), (412, 234), (536, 181), (611, 167),
                       (682, 205), (746, 227), (832, 215), (960, 137)]
        default:
            skyLine = [(0, 111), (287, 162), (434, 233), (465, 211), (494, 220), (526, 201), (600, 243),
                       (648, 231), (700, 256), (759, 226), (817, 181), (833, 193), (897, 147), (960, 190)]
        }
        range(canvas, skyLine, layer: 0, waterline: 318)
        if style == 1 {
            var ice = Path()
            let points: [Point] = [(746, 78), (700, 172), (724, 150), (710, 196), (745, 129), (763, 160),
                                   (760, 124), (785, 148), (771, 115)]
            ice.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
            canvas.fill(ice, with: .color(.white.opacity(0.88)))
        }
        range(canvas, [(0, 74), (255, 133), (375, 188), (460, 242), (541, 251), (630, 277),
                       (710, 291), (790, 249), (852, 233), (960, 171)], layer: 1, waterline: 320)
        range(canvas, [(0, 97), (176, 138), (310, 208), (410, 242), (476, 289), (560, 304), (648, 329)],
              layer: 2, waterline: 329)
        range(canvas, [(603, 340), (712, 310), (777, 296), (830, 258), (881, 242), (960, 199)],
              layer: 3, waterline: 340)
        range(canvas, [(0, 141), (121, 192), (178, 200), (305, 266), (345, 306), (417, 331), (538, 364)],
              layer: 3, waterline: 364)
        range(canvas, [(734, 377), (831, 348), (902, 305), (960, 284)], layer: 4, waterline: 377)
        range(canvas, [(0, 252), (93, 289), (198, 375), (305, 396), (369, 419)], layer: 4, waterline: 419)
    }

    private func range(_ canvas: GraphicsContext, _ vertices: [Point], layer: Int, waterline: CGFloat) {
        var hill = Path()
        hill.move(to: CGPoint(x: vertices[0].x, y: waterline))
        for (a, b) in zip(vertices, vertices.dropFirst()) {
            let steps = max(1, Int((b.x - a.x) / (small ? 10 : 2)))
            for j in 0..<steps {
                let t = CGFloat(j) / CGFloat(steps)
                let x = a.x + (b.x - a.x) * t
                let y = a.y + (b.y - a.y) * t
                let seed = Int(x) + layer * 201
                let roughness = noise(seed) * 3 + noise(seed / 7) * 5 + noise(seed / 23) * 8 - 8
                hill.addLine(to: CGPoint(x: x, y: y + roughness * (style == 2 ? 0.3 : 1) * sin(.pi * t)))
            }
        }
        guard let last = vertices.last else { return }
        hill.addLine(to: CGPoint(x: last.x, y: last.y))
        hill.addLine(to: CGPoint(x: last.x, y: waterline))
        hill.closeSubpath()
        let ink = color(palette.hills[layer])
        let haze = color(layer < 2 ? palette.sky[2] : palette.water[1])
        canvas.fill(hill, with: wash([ink, haze], from: waterline - 94, to: waterline + CGFloat(layer * 23 + 12)))
        var reflection = canvas
        reflection.translateBy(x: 0, y: waterline * 1.68)
        reflection.scaleBy(x: 1, y: -0.68)
        reflection.fill(hill, with: wash([ink.opacity(0), ink.opacity(0.58)], from: waterline - 182, to: waterline))
    }

    private func ripples(_ canvas: GraphicsContext) {
        for bright in [false, true] {
            var flecks = Path()
            for i in 0..<(small ? 60 : 300) {
                let depth = noise(i + 4)
                let y = 341 + depth * 196
                let spread = (noise(i + 40) + noise(i + 90) - 1) * (61 + 116 * depth)
                let x = bright ? palette.sun.x + spread : noise(i + 10) * 960
                if (x < 369 && y < 419) || (x < 538 && y < 364) || (x > 734 && y < 377) { continue }
                let width = (3 + 26 * noise(i + 100)) * (depth + 0.45)
                flecks.addEllipse(in: CGRect(x: x - width / 2, y: y, width: width, height: 0.5 + depth * 1.7))
            }
            let tint = color(palette.light)
            canvas.fill(flecks, with: wash([tint.opacity(bright ? 0.9 : 0.35), tint.opacity(0.08)], from: 344, to: 532))
        }
    }

    private func sailboat(_ canvas: GraphicsContext) {
        var boat = canvas
        boat.translateBy(x: style == 0 ? 627 : 702, y: 403)
        let white = color(palette.light)
        var sails = Path()
        sails.move(to: CGPoint(x: -4, y: -63))
        sails.addQuadCurve(to: CGPoint(x: -28, y: -11), control: CGPoint(x: -12, y: -31))
        sails.addLine(to: CGPoint(x: -4, y: -11))
        sails.closeSubpath()
        sails.move(to: CGPoint(x: -1, y: -55))
        sails.addQuadCurve(to: CGPoint(x: 22, y: -9), control: CGPoint(x: 18, y: -32))
        sails.addLine(to: CGPoint(x: -1, y: -11))
        sails.closeSubpath()
        boat.fill(sails, with: .color(white))
        var hull = Path()
        hull.addLines([CGPoint(x: -32, y: -8), CGPoint(x: 28, y: -6), CGPoint(x: 22, y: 0), CGPoint(x: -22, y: 0)])
        boat.fill(hull, with: .color(color(palette.hills[5])))
        boat.fill(Path(ellipseIn: CGRect(x: -48, y: 0, width: 112, height: 1.5)), with: .color(white.opacity(0.74)))
        boat.scaleBy(x: 1, y: -0.76)
        boat.fill(sails, with: wash([.clear, white.opacity(0.36)], from: -60, to: 0))
    }

    private func forest(_ canvas: GraphicsContext) {
        for side in [-1, 1] {
            var grove = canvas
            if side == 1 {
                grove.translateBy(x: 960, y: 18)
                grove.scaleBy(x: -1, y: 1)
            }
            let width: CGFloat = side == 1 ? 237 : 461
            var trees = Path()
            var bank = Path()
            bank.move(to: CGPoint(x: 0, y: 540))
            let count = small ? 40 : 90
            for i in 0...count {
                let t = CGFloat(i) / CGFloat(count)
                let x = t * width
                let y = 420 + 120 * t + 15 * noise(i)
                let height = (28 + 157 * (1 - t)) * (0.3 + noise(i + side * 37))
                bank.addLine(to: CGPoint(x: x, y: y - 19))
                trees.move(to: CGPoint(x: x, y: y - height))
                for j in 1...9 {
                    let depth = CGFloat(j) / 10
                    let branch = height * (0.02 + 0.18 * depth) * (0.7 + noise(i + j) * 0.5)
                    let tip = y - height * (1 - depth)
                    trees.addLine(to: CGPoint(x: x + branch, y: tip))
                    trees.addLine(to: CGPoint(x: x + branch * 0.46, y: tip - height * 0.045))
                }
                trees.addLine(to: CGPoint(x: x, y: y + 6))
                for j in (1...9).reversed() {
                    let depth = CGFloat(j) / 10
                    let branch = height * (0.02 + 0.18 * depth) * (0.7 + noise(i - j) * 0.5)
                    let tip = y - height * (1 - depth)
                    trees.addLine(to: CGPoint(x: x - branch * 0.46, y: tip - height * 0.045))
                    trees.addLine(to: CGPoint(x: x - branch, y: tip))
                }
                trees.closeSubpath()
            }
            bank.addLine(to: CGPoint(x: width, y: 540))
            grove.fill(bank, with: .color(color(palette.hills[5])))
            grove.fill(trees, with: .color(color(palette.hills[5])))
        }
    }
}
