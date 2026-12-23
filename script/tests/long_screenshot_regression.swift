import AppKit
import CoreGraphics
import Foundation

private struct RegressionFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() {
        throw RegressionFailure(description: message)
    }
}

// MARK: - Deterministic Synthetic Scene Renderers

private func makeContext(width: Int, height: Int) throws -> CGContext {
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: LongScreenshotPixelBuffer.bitmapInfo
    ) else {
        throw RegressionFailure(description: "Failed to allocate CGContext \(width)x\(height)")
    }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldSmoothFonts(true)
    return ctx
}

private func drawText(_ ctx: CGContext, _ text: String, x: CGFloat, yTop: CGFloat, totalH: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(str)
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: x, y: totalH - yTop - size)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

private func fillRectTop(_ ctx: CGContext, x: CGFloat, yTop: CGFloat, w: CGFloat, h: CGFloat, totalH: CGFloat, color: NSColor, radius: CGFloat = 0) {
    let rect = CGRect(x: x, y: totalH - yTop - h, width: w, height: h)
    ctx.saveGState()
    ctx.setFillColor(color.cgColor)
    if radius > 0 {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
    } else {
        ctx.fill(rect)
    }
    ctx.restoreGState()
}

private func strokeRectTop(_ ctx: CGContext, x: CGFloat, yTop: CGFloat, w: CGFloat, h: CGFloat, totalH: CGFloat, color: NSColor, lineWidth: CGFloat = 2, radius: CGFloat = 0) {
    let rect = CGRect(x: x, y: totalH - yTop - h, width: w, height: h)
    ctx.saveGState()
    ctx.setStrokeColor(color.cgColor)
    ctx.setLineWidth(lineWidth)
    if radius > 0 {
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.strokePath()
    } else {
        ctx.stroke(rect)
    }
    ctx.restoreGState()
}

private func drawQuotaRing(_ ctx: CGContext, centerX: CGFloat, centerYTop: CGFloat, radius: CGFloat, totalH: CGFloat, fraction: CGFloat, color: NSColor, label: String, scale: CGFloat) {
    let cy = totalH - centerYTop
    ctx.saveGState()
    ctx.setLineWidth(8 * scale)
    ctx.setStrokeColor(NSColor(calibratedWhite: 0.88, alpha: 1).cgColor)
    ctx.addArc(center: CGPoint(x: centerX, y: cy), radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    ctx.setLineCap(.round)
    ctx.setStrokeColor(color.cgColor)
    let start = CGFloat.pi / 2
    let end = start - .pi * 2 * fraction
    ctx.addArc(center: CGPoint(x: centerX, y: cy), radius: radius, startAngle: start, endAngle: end, clockwise: true)
    ctx.strokePath()
    ctx.restoreGState()

    drawText(ctx, label, x: centerX - 18 * scale, yTop: centerYTop - 8 * scale, totalH: totalH, size: 15 * scale, weight: .bold, color: NSColor(calibratedWhite: 0.14, alpha: 1))
}

private struct RenderedScene {
    let width: Int
    let viewportHeight: Int
    let stickyTop: Int
    let stickyBottom: Int
    let contentHeight: Int
    let bodyImage: CGImage
    let headerImage: CGImage?
    let footerImage: CGImage?
    let scale: CGFloat

    var maxScrollY: Int {
        max(0, contentHeight - (viewportHeight - stickyTop - stickyBottom))
    }

    func frame(scrollY: Int, extraBlankBottom: Int = 0, spinnerPhase: Int? = nil) throws -> LongScreenshotPixelBuffer {
        let ctx = try makeContext(width: width, height: viewportHeight)
        fillRectTop(ctx, x: 0, yTop: 0, w: CGFloat(width), h: CGFloat(viewportHeight), totalH: CGFloat(viewportHeight), color: NSColor(calibratedWhite: 0.96, alpha: 1))

        let vpBodyH = viewportHeight - stickyTop - stickyBottom
        let clamped = max(0, scrollY)
        let availableBodyH = max(0, min(vpBodyH, contentHeight - clamped))
        if availableBodyH > 0,
           let slice = bodyImage.cropping(to: CGRect(x: 0, y: clamped, width: width, height: availableBodyH)) {
            let destY = CGFloat(stickyBottom + (vpBodyH - availableBodyH))
            ctx.draw(slice, in: CGRect(x: 0, y: destY, width: CGFloat(width), height: CGFloat(availableBodyH)))
        }
        _ = extraBlankBottom

        if let spinnerPhase {
            let cx = CGFloat(width) - 52 * scale
            let cyTop = CGFloat(stickyTop + 26 * Int(scale))
            let angle = CGFloat(spinnerPhase % 8) * .pi / 4
            fillRectTop(ctx, x: cx - 14 * scale, yTop: cyTop - 14 * scale, w: 28 * scale, h: 28 * scale, totalH: CGFloat(viewportHeight), color: NSColor(calibratedWhite: 0.96, alpha: 1), radius: 14 * scale)
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemBlue.cgColor)
            ctx.setLineWidth(3 * scale)
            ctx.addArc(center: CGPoint(x: cx, y: CGFloat(viewportHeight) - cyTop), radius: 8 * scale, startAngle: angle, endAngle: angle + .pi * 1.2, clockwise: false)
            ctx.strokePath()
            ctx.restoreGState()
        }

        if let header = headerImage, stickyTop > 0 {
            ctx.draw(header, in: CGRect(x: 0, y: CGFloat(viewportHeight - stickyTop), width: CGFloat(width), height: CGFloat(stickyTop)))
        }
        if let footer = footerImage, stickyBottom > 0 {
            ctx.draw(footer, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(stickyBottom)))
        }

        guard let img = ctx.makeImage(), let buf = LongScreenshotPixelBuffer(cgImage: img, scale: scale) else {
            throw RegressionFailure(description: "Failed to render frame at scrollY=\(scrollY)")
        }
        return buf
    }

    func groundTruth(extraBlankBottom: Int = 0) throws -> CGImage {
        let totalH = stickyTop + contentHeight + extraBlankBottom + stickyBottom
        let ctx = try makeContext(width: width, height: totalH)
        fillRectTop(ctx, x: 0, yTop: 0, w: CGFloat(width), h: CGFloat(totalH), totalH: CGFloat(totalH), color: NSColor(calibratedWhite: 0.96, alpha: 1))
        ctx.draw(bodyImage, in: CGRect(x: 0, y: CGFloat(stickyBottom + extraBlankBottom), width: CGFloat(width), height: CGFloat(contentHeight)))
        if let header = headerImage, stickyTop > 0 {
            ctx.draw(header, in: CGRect(x: 0, y: CGFloat(totalH - stickyTop), width: CGFloat(width), height: CGFloat(stickyTop)))
        }
        if let footer = footerImage, stickyBottom > 0 {
            ctx.draw(footer, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(stickyBottom)))
        }
        guard let img = ctx.makeImage() else {
            throw RegressionFailure(description: "Failed to render ground truth")
        }
        return img
    }
}

private func meanPixelDiff(_ a: CGImage, _ b: CGImage) throws -> Double {
    guard a.width == b.width, a.height == b.height else {
        throw RegressionFailure(description: "Size mismatch: got \(a.width)x\(a.height), expected \(b.width)x\(b.height)")
    }
    guard let ba = LongScreenshotPixelBuffer(cgImage: a),
          let bb = LongScreenshotPixelBuffer(cgImage: b) else {
        throw RegressionFailure(description: "Failed to extract pixel buffers for diff")
    }
    var diffSum: Int = 0
    let total = ba.width * ba.height * 3
    ba.bytes.withUnsafeBufferPointer { ab in
        bb.bytes.withUnsafeBufferPointer { bb in
            for i in stride(from: 0, to: ba.bytes.count, by: 4) {
                diffSum += abs(Int(ab[i]) - Int(bb[i]))
                    + abs(Int(ab[i + 1]) - Int(bb[i + 1]))
                    + abs(Int(ab[i + 2]) - Int(bb[i + 2]))
            }
        }
    }
    return Double(diffSum) / Double(total * 255)
}

private func makeAICenterScene(scale: CGFloat = 2) throws -> RenderedScene {
    let w = Int(796 * scale)
    let vpH = Int(560 * scale)
    let headerH = Int(96 * scale)
    let bodyH = Int(1080 * scale)

    // Sticky Header ("AI 中心" + client tab bar)
    let hCtx = try makeContext(width: w, height: headerH)
    fillRectTop(hCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(headerH), totalH: CGFloat(headerH), color: .white)
    drawText(hCtx, "AI 中心", x: 24 * scale, yTop: 14 * scale, totalH: CGFloat(headerH), size: 22 * scale, weight: .bold, color: NSColor(calibratedWhite: 0.10, alpha: 1))
    fillRectTop(hCtx, x: 24 * scale, yTop: 52 * scale, w: 320 * scale, h: 30 * scale, totalH: CGFloat(headerH), color: NSColor(calibratedWhite: 0.94, alpha: 1), radius: 8 * scale)
    fillRectTop(hCtx, x: 28 * scale, yTop: 55 * scale, w: 100 * scale, h: 24 * scale, totalH: CGFloat(headerH), color: .white, radius: 6 * scale)
    drawText(hCtx, "Antigravity", x: 40 * scale, yTop: 59 * scale, totalH: CGFloat(headerH), size: 12 * scale, weight: .semibold, color: .systemBlue)
    drawText(hCtx, "Codex", x: 158 * scale, yTop: 59 * scale, totalH: CGFloat(headerH), size: 12 * scale, weight: .medium, color: NSColor(calibratedWhite: 0.35, alpha: 1))
    drawText(hCtx, "WorkBuddy", x: 248 * scale, yTop: 59 * scale, totalH: CGFloat(headerH), size: 12 * scale, weight: .medium, color: NSColor(calibratedWhite: 0.35, alpha: 1))
    fillRectTop(hCtx, x: 0, yTop: CGFloat(headerH) - 1 * scale, w: CGFloat(w), h: 1 * scale, totalH: CGFloat(headerH), color: NSColor(calibratedWhite: 0.86, alpha: 1))
    let headerImg = hCtx.makeImage()!

    // Body: 3 identical-layout account cards with distinct names/quotas + bottom "添加模型" & empty state
    let bCtx = try makeContext(width: w, height: bodyH)
    fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.96, alpha: 1))
    let accounts: [(name: String, email: String, plan: String, quota: CGFloat, label: String, color: NSColor, reset: String)] = [
        ("主账号 Alpha", "alpha.team@example.invalid", "Ultra · 每月重置", 0.86, "86%", .systemGreen, "剩余 18 天 4 小时"),
        ("测试账号 Beta", "beta.qa@example.invalid", "Pro · 每周重置", 0.41, "41%", .systemOrange, "剩余 2 天 11 小时"),
        ("备用账号 Gamma", "gamma.backup@example.invalid", "Starter · 每日重置", 0.12, "12%", .systemRed, "剩余 5 小时 20 分钟"),
    ]
    let cardW = CGFloat(w) - 48 * scale
    let cardH = 252 * scale
    let gap = 28 * scale
    for (idx, acct) in accounts.enumerated() {
        let topY = 24 * scale + CGFloat(idx) * (cardH + gap)
        fillRectTop(bCtx, x: 24 * scale, yTop: topY, w: cardW, h: cardH, totalH: CGFloat(bodyH), color: .white, radius: 14 * scale)
        strokeRectTop(bCtx, x: 24 * scale, yTop: topY, w: cardW, h: cardH, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.87, alpha: 1), lineWidth: 1 * scale, radius: 14 * scale)
        drawText(bCtx, acct.name, x: 48 * scale, yTop: topY + 26 * scale, totalH: CGFloat(bodyH), size: 19 * scale, weight: .bold, color: NSColor(calibratedWhite: 0.10, alpha: 1))
        drawText(bCtx, acct.email, x: 48 * scale, yTop: topY + 60 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.42, alpha: 1))
        drawText(bCtx, acct.plan, x: 48 * scale, yTop: topY + 96 * scale, totalH: CGFloat(bodyH), size: 13 * scale, weight: .medium, color: acct.color)
        drawText(bCtx, acct.reset, x: 48 * scale, yTop: topY + 132 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.32, alpha: 1))
        fillRectTop(bCtx, x: 48 * scale, yTop: topY + 186 * scale, w: 120 * scale, h: 34 * scale, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.94, alpha: 1), radius: 8 * scale)
        drawText(bCtx, "切换此账号", x: 68 * scale, yTop: topY + 194 * scale, totalH: CGFloat(bodyH), size: 12 * scale, weight: .medium, color: NSColor(calibratedWhite: 0.18, alpha: 1))
        drawQuotaRing(bCtx, centerX: CGFloat(w) - 120 * scale, centerYTop: topY + 126 * scale, radius: 52 * scale, totalH: CGFloat(bodyH), fraction: acct.quota, color: acct.color, label: acct.label, scale: scale)
    }

    // Bottom "添加模型" + empty state
    let footerTop = 24 * scale + CGFloat(accounts.count) * (cardH + gap) + 12 * scale
    fillRectTop(bCtx, x: 24 * scale, yTop: footerTop, w: cardW, h: 170 * scale, totalH: CGFloat(bodyH), color: .white, radius: 14 * scale)
    strokeRectTop(bCtx, x: 24 * scale, yTop: footerTop, w: cardW, h: 170 * scale, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.85, alpha: 1), lineWidth: 1 * scale, radius: 14 * scale)
    fillRectTop(bCtx, x: CGFloat(w) / 2 - 74 * scale, yTop: footerTop + 44 * scale, w: 148 * scale, h: 38 * scale, totalH: CGFloat(bodyH), color: .systemBlue, radius: 9 * scale)
    drawText(bCtx, "添加模型", x: CGFloat(w) / 2 - 30 * scale, yTop: footerTop + 53 * scale, totalH: CGFloat(bodyH), size: 14 * scale, weight: .semibold, color: .white)
    drawText(bCtx, "暂无其他自定义模型配置", x: CGFloat(w) / 2 - 86 * scale, yTop: footerTop + 108 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.45, alpha: 1))
    let bodyImg = bCtx.makeImage()!

    return RenderedScene(width: w, viewportHeight: vpH, stickyTop: headerH, stickyBottom: 0, contentHeight: bodyH, bodyImage: bodyImg, headerImage: headerImg, footerImage: nil, scale: scale)
}

private func makeChatScene() throws -> RenderedScene {
    let w = 680
    let vpH = 520
    let headerH = 58
    let footerH = 64
    let bodyH = 1100

    let hCtx = try makeContext(width: w, height: headerH)
    fillRectTop(hCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(headerH), totalH: CGFloat(headerH), color: NSColor(calibratedWhite: 0.99, alpha: 1))
    drawText(hCtx, "研发群聊 · 长截图联调", x: 20, yTop: 18, totalH: CGFloat(headerH), size: 17, weight: .bold, color: .black)
    fillRectTop(hCtx, x: 0, yTop: CGFloat(headerH - 1), w: CGFloat(w), h: 1, totalH: CGFloat(headerH), color: NSColor(calibratedWhite: 0.85, alpha: 1))
    let header = hCtx.makeImage()!

    let fCtx = try makeContext(width: w, height: footerH)
    fillRectTop(fCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(footerH), totalH: CGFloat(footerH), color: NSColor(calibratedWhite: 0.98, alpha: 1))
    fillRectTop(fCtx, x: 0, yTop: 0, w: CGFloat(w), h: 1, totalH: CGFloat(footerH), color: NSColor(calibratedWhite: 0.85, alpha: 1))
    fillRectTop(fCtx, x: 20, yTop: 14, w: 540, h: 36, totalH: CGFloat(footerH), color: .white, radius: 10)
    strokeRectTop(fCtx, x: 20, yTop: 14, w: 540, h: 36, totalH: CGFloat(footerH), color: NSColor(calibratedWhite: 0.82, alpha: 1), lineWidth: 1, radius: 10)
    drawText(fCtx, "输入消息…", x: 34, yTop: 24, totalH: CGFloat(footerH), size: 13, color: NSColor(calibratedWhite: 0.5, alpha: 1))
    fillRectTop(fCtx, x: 576, yTop: 14, w: 84, h: 36, totalH: CGFloat(footerH), color: .systemBlue, radius: 10)
    drawText(fCtx, "发送", x: 604, yTop: 23, totalH: CGFloat(footerH), size: 13, weight: .semibold, color: .white)
    let footer = fCtx.makeImage()!

    let bCtx = try makeContext(width: w, height: bodyH)
    fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.95, alpha: 1))
    for i in 0..<12 {
        let isMine = i % 2 == 1
        let yTop = CGFloat(20 + i * 88)
        let bx: CGFloat = isMine ? 220 : 24
        let bw: CGFloat = 430
        let bg = isMine ? NSColor(calibratedRed: 0.82, green: 0.92, blue: 1.0, alpha: 1) : .white
        fillRectTop(bCtx, x: bx, yTop: yTop, w: bw, h: 64, totalH: CGFloat(bodyH), color: bg, radius: 12)
        drawText(bCtx, "消息 #\(i + 1) · \(isMine ? "我" : "成员\(i % 3 + 1)")：拼接验证内容 \(1000 + i * 37)", x: bx + 18, yTop: yTop + 20, totalH: CGFloat(bodyH), size: 14, color: NSColor(calibratedWhite: 0.12, alpha: 1))
    }
    let body = bCtx.makeImage()!
    return RenderedScene(width: w, viewportHeight: vpH, stickyTop: headerH, stickyBottom: footerH, contentHeight: bodyH, bodyImage: body, headerImage: header, footerImage: footer, scale: 1)
}

private func makeWebpageScene() throws -> RenderedScene {
    let w = 720
    let vpH = 480
    let headerH = 54
    let bodyH = 1280
    let hCtx = try makeContext(width: w, height: headerH)
    fillRectTop(hCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(headerH), totalH: CGFloat(headerH), color: NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.22, alpha: 1))
    drawText(hCtx, "OneBoard Docs  ·  Guide  ·  Releases", x: 24, yTop: 18, totalH: CGFloat(headerH), size: 16, weight: .semibold, color: .white)
    let header = hCtx.makeImage()!

    let bCtx = try makeContext(width: w, height: bodyH)
    fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: .white)
    fillRectTop(bCtx, x: 32, yTop: 24, w: 656, h: 180, totalH: CGFloat(bodyH), color: NSColor(calibratedRed: 0.18, green: 0.42, blue: 0.78, alpha: 1), radius: 12)
    drawText(bCtx, "Hero Banner: Scrolling Capture v2", x: 56, yTop: 94, totalH: CGFloat(bodyH), size: 26, weight: .bold, color: .white)
    let lines = [
        "1. Multi-region block agreement prevents card-to-card mis-stitching.",
        "2. Full-resolution refinement aligns crisp Retina glyphs within 0px.",
        "3. Content-aware seams steer cleanly between paragraphs and rings.",
        "4. Sticky headers and footers are detected and retained once.",
        "5. Natural upward scrolling lets users inspect without corruption.",
        "6. Fast scroll jumps pause safely and recover automatically.",
        "7. Bottom rubber-band bounce rolls back blank overscroll tails.",
        "8. Local animations and blinking cursors never trigger fake shifts.",
    ]
    for i in 0..<24 {
        let yTop = CGFloat(236 + i * 42)
        drawText(bCtx, "Paragraph \(i + 1): \(lines[i % lines.count])", x: 36, yTop: yTop, totalH: CGFloat(bodyH), size: 14, color: NSColor(calibratedWhite: 0.15, alpha: 1))
    }
    let body = bCtx.makeImage()!
    return RenderedScene(width: w, viewportHeight: vpH, stickyTop: headerH, stickyBottom: 0, contentHeight: bodyH, bodyImage: body, headerImage: header, footerImage: nil, scale: 1)
}

private func makeCodeEditorScene() throws -> RenderedScene {
    let w = 700
    let vpH = 440
    let bodyH = 1040
    let bCtx = try makeContext(width: w, height: bodyH)
    fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 1))
    let snippets = [
        "let match = LongScreenshotAlignmentMatcher.match(prev, next)",
        "guard match.agreedBlocks >= required else { return nil }",
        "let seam = LongScreenshotSeamFinder.bestSeamRow(frontier, next)",
        "committedBodyStrips.append(strip)",
        "return composeFinalImage(logicalWidth: selection.width)",
    ]
    for i in 0..<34 {
        let yTop = CGFloat(18 + i * 30)
        drawText(bCtx, String(format: "%02d", i + 1), x: 18, yTop: yTop, totalH: CGFloat(bodyH), size: 13, color: NSColor(calibratedWhite: 0.48, alpha: 1))
        drawText(bCtx, "\(snippets[i % snippets.count]) // step=\(i)", x: 64, yTop: yTop, totalH: CGFloat(bodyH), size: 13, color: i % 2 == 0 ? NSColor(calibratedRed: 0.65, green: 0.85, blue: 1.0, alpha: 1) : NSColor(calibratedRed: 0.78, green: 0.92, blue: 0.65, alpha: 1))
    }
    let body = bCtx.makeImage()!
    return RenderedScene(width: w, viewportHeight: vpH, stickyTop: 0, stickyBottom: 0, contentHeight: bodyH, bodyImage: body, headerImage: nil, footerImage: nil, scale: 1)
}

private func makeRepeatingTableScene(identicalRows: Bool) throws -> RenderedScene {
    let w = 680
    let vpH = 440
    let bodyH = 960
    let bCtx = try makeContext(width: w, height: bodyH)
    fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: .white)
    for i in 0..<20 {
        let yTop = CGFloat(12 + i * 46)
        fillRectTop(bCtx, x: 16, yTop: yTop, w: 648, h: 42, totalH: CGFloat(bodyH), color: i % 2 == 0 ? .white : NSColor(calibratedWhite: 0.965, alpha: 1))
        fillRectTop(bCtx, x: 16, yTop: yTop + 42, w: 648, h: 1, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.86, alpha: 1))
        let rowLabel = identicalRows ? "ROW-FIXED    |   Status: OK    |   Latency: 12 ms" : String(format: "ROW-%04d     |   Node-%02d      |   Latency: %02d ms", i * 17 + 101, i + 1, 10 + (i * 7) % 85)
        drawText(bCtx, rowLabel, x: 32, yTop: yTop + 12, totalH: CGFloat(bodyH), size: 14, weight: .medium, color: NSColor(calibratedWhite: 0.14, alpha: 1))
    }
    let body = bCtx.makeImage()!
    return RenderedScene(width: w, viewportHeight: vpH, stickyTop: 0, stickyBottom: 0, contentHeight: bodyH, bodyImage: body, headerImage: nil, footerImage: nil, scale: 1)
}

private func makeLowTextureDocScene() throws -> RenderedScene {
    let w = 680
    let vpH = 460
    let bodyH = 980
    let bCtx = try makeContext(width: w, height: bodyH)
    fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: .white)
    let headings = ["引言与目标", "拼接原则", "固定区域", "回滚恢复", "接缝选择", "内存控制", "验收标准", "附录说明"]
    for i in 0..<headings.count {
        let yTop = CGFloat(40 + i * 114)
        fillRectTop(bCtx, x: 40, yTop: yTop + 32, w: 600, h: 1, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.86, alpha: 1))
        drawText(bCtx, "第 \(i + 1) 章 · \(headings[i])", x: 40, yTop: yTop, totalH: CGFloat(bodyH), size: 16, weight: .semibold, color: NSColor(calibratedWhite: 0.15, alpha: 1))
        drawText(bCtx, "说明文字编号 \(i + 1)：仅保留极少正文与细线。", x: 40, yTop: yTop + 48, totalH: CGFloat(bodyH), size: 13, color: NSColor(calibratedWhite: 0.40, alpha: 1))
    }
    let body = bCtx.makeImage()!
    return RenderedScene(width: w, viewportHeight: vpH, stickyTop: 0, stickyBottom: 0, contentHeight: bodyH, bodyImage: body, headerImage: nil, footerImage: nil, scale: 1)
}

private func runSequence(scene: RenderedScene, scrollYs: [Int], timestamps: [TimeInterval]? = nil) throws -> (LongScreenshotSessionEngine, [LongCaptureStepResult]) {
    let initial = try scene.frame(scrollY: scrollYs[0])
    let engine = LongScreenshotSessionEngine(initialFrame: initial, scale: scene.scale)
    var results: [LongCaptureStepResult] = []
    for (idx, sy) in scrollYs.dropFirst().enumerated() {
        let ts = timestamps?[idx + 1] ?? Double(idx + 1) * 0.08
        let f = try scene.frame(scrollY: sy)
        results.append(engine.process(frame: f, timestamp: ts))
    }
    return (engine, results)
}

@main
struct LongScreenshotRegression {
    static func main() {
        do {
            try testAICenterReplica()
            try testAICenterSmooth30fpsScroll()
            try testSidebarDocumentWithRepeatingTable()
            try testCardToCardMisStitchRejected()
            try testNaturalScrollBackAndResume()
            try testFastScrollLostOverlapAndRecovery()
            try testRubberBandBounce()
            try testLocalAnimationResilience()
            try testDiverseScenes()
            try testGestureGroupedUndo()
            try testMemoryBudgetAndRetinaConsistency()
            try testOverlayClearanceAndPanelLayout()
            print("ALL LONG SCREENSHOT REGRESSION CHECKS PASSED")
        } catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func testAICenterReplica() throws {
        let scene = try makeAICenterScene(scale: 2)
        let steps = stride(from: 0, through: scene.maxScrollY, by: 190).map { $0 } + [scene.maxScrollY]
        let (engine, _) = try runSequence(scene: scene, scrollYs: steps)
        try expect(engine.stickyTop > Int(140) && engine.stickyTop <= Int(210), "Expected sticky header detection on AI Center, got stickyTop=\(engine.stickyTop)")
        let output = engine.composeFinalImage(logicalWidth: 796)!
        let outCG = output.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let truth = try scene.groundTruth()
        let diff = try meanPixelDiff(outCG, truth)
        try expect(diff < 0.002, "AI Center final image diff too high: \(diff)")
        try expect(abs(output.size.width - 796) < 0.5, "Logical width mismatch: \(output.size.width)")
        try expect(abs(output.size.height - CGFloat(truth.height) / 2.0) < 1.0, "Logical height mismatch: \(output.size.height) vs \(CGFloat(truth.height) / 2.0)")
        try expect(engine.latestSeamSnapshot != nil, "Missing latest seam snapshot")
        print("PASS: AI Center 2x Retina replica (stickyHeader=\(engine.stickyTop)px, diff=\(String(format: "%.6f", diff)))")
    }

    private static func testAICenterSmooth30fpsScroll() throws {
        // 复现真实 AI 中心页面尺寸（1792 × 1447 px，奇数高度、2× Retina、约 260px 固定页头、
        // 三张大面积白底卡片且底部都包含完全相同的 100% 紫色 Codex/Claude 圆环）+ 30fps 渐进平滑滚动。
        let scale: CGFloat = 2
        let w = 1792
        let vpH = 1447
        let headerH = 260
        let bodyH = 2520

        let hCtx = try makeContext(width: w, height: headerH)
        fillRectTop(hCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(headerH), totalH: CGFloat(headerH), color: .white)
        drawText(hCtx, "AI 中心", x: 36 * scale, yTop: 18 * scale, totalH: CGFloat(headerH), size: 22 * scale, weight: .bold, color: NSColor(calibratedWhite: 0.10, alpha: 1))
        fillRectTop(hCtx, x: 36 * scale, yTop: 56 * scale, w: 196 * scale, h: 30 * scale, totalH: CGFloat(headerH), color: NSColor(calibratedWhite: 0.94, alpha: 1), radius: 8 * scale)
        fillRectTop(hCtx, x: 39 * scale, yTop: 59 * scale, w: 96 * scale, h: 24 * scale, totalH: CGFloat(headerH), color: NSColor.systemBlue.withAlphaComponent(0.16), radius: 6 * scale)
        drawText(hCtx, "Agent 客户端", x: 48 * scale, yTop: 63 * scale, totalH: CGFloat(headerH), size: 12 * scale, weight: .semibold, color: .systemBlue)
        drawText(hCtx, "供应商", x: 158 * scale, yTop: 63 * scale, totalH: CGFloat(headerH), size: 12 * scale, weight: .medium, color: NSColor(calibratedWhite: 0.35, alpha: 1))
        drawText(hCtx, "ChatGPT 1    Claude Code    Antigravity 3    WorkBuddy 1", x: 42 * scale, yTop: 98 * scale, totalH: CGFloat(headerH), size: 12 * scale, weight: .medium, color: NSColor(calibratedWhite: 0.28, alpha: 1))
        fillRectTop(hCtx, x: 0, yTop: CGFloat(headerH - 2), w: CGFloat(w), h: 2, totalH: CGFloat(headerH), color: NSColor(calibratedWhite: 0.88, alpha: 1))
        let headerImg = hCtx.makeImage()!

        let bCtx = try makeContext(width: w, height: bodyH)
        fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.97, alpha: 1))
        let cards: [(email: String, fiveH: CGFloat, fiveL: String, sevenD: CGFloat, sevenL: String, reset: String)] = [
            ("alpha.demo@example.invalid", 0.92, "92%", 0.81, "81%", "重置: 21:14"),
            ("beta.demo@example.invalid", 0.46, "46%", 0.64, "64%", "重置: 20:32"),
            ("gamma.demo@example.invalid", 0.71, "71%", 0.32, "32%", "重置: 19:57"),
        ]
        let cardW = CGFloat(w) - 72 * scale
        let cardH = 340 * scale
        let cardGap = 24 * scale
        for (idx, c) in cards.enumerated() {
            let topY = 20 * scale + CGFloat(idx) * (cardH + cardGap)
            fillRectTop(bCtx, x: 36 * scale, yTop: topY, w: cardW, h: cardH, totalH: CGFloat(bodyH), color: .white, radius: 14 * scale)
            strokeRectTop(bCtx, x: 36 * scale, yTop: topY, w: cardW, h: cardH, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.89, alpha: 1), lineWidth: 1 * scale, radius: 14 * scale)
            drawText(bCtx, c.email, x: 64 * scale, yTop: topY + 22 * scale, totalH: CGFloat(bodyH), size: 15 * scale, weight: .semibold, color: NSColor(calibratedWhite: 0.12, alpha: 1))
            drawText(bCtx, "刚刚更新", x: 64 * scale, yTop: topY + 46 * scale, totalH: CGFloat(bodyH), size: 11 * scale, color: NSColor(calibratedWhite: 0.48, alpha: 1))
            // Gemini row
            drawQuotaRing(bCtx, centerX: 98 * scale, centerYTop: topY + 128 * scale, radius: 26 * scale, totalH: CGFloat(bodyH), fraction: c.fiveH, color: .systemBlue, label: c.fiveL, scale: 1.1)
            drawText(bCtx, "5 小时 · \(c.reset)", x: 140 * scale, yTop: topY + 118 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.25, alpha: 1))
            drawQuotaRing(bCtx, centerX: 460 * scale, centerYTop: topY + 128 * scale, radius: 26 * scale, totalH: CGFloat(bodyH), fraction: c.sevenD, color: .systemBlue, label: c.sevenL, scale: 1.1)
            drawText(bCtx, "7 天", x: 502 * scale, yTop: topY + 118 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.25, alpha: 1))
            // Identical Codex/Claude row across all 3 cards (100% purple rings)
            drawQuotaRing(bCtx, centerX: 98 * scale, centerYTop: topY + 250 * scale, radius: 26 * scale, totalH: CGFloat(bodyH), fraction: 1.0, color: .systemPurple, label: "100%", scale: 1.1)
            drawText(bCtx, "5 小时 · 重置时间待服务端返回", x: 140 * scale, yTop: topY + 240 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.25, alpha: 1))
            drawQuotaRing(bCtx, centerX: 460 * scale, centerYTop: topY + 250 * scale, radius: 26 * scale, totalH: CGFloat(bodyH), fraction: 1.0, color: .systemPurple, label: "100%", scale: 1.1)
            drawText(bCtx, "7 天 · 重置时间待服务端返回", x: 502 * scale, yTop: topY + 240 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.25, alpha: 1))
        }
        let footerTop = 20 * scale + CGFloat(cards.count) * (cardH + cardGap) + 12 * scale
        fillRectTop(bCtx, x: 36 * scale, yTop: footerTop, w: cardW, h: 120 * scale, totalH: CGFloat(bodyH), color: .white, radius: 14 * scale)
        fillRectTop(bCtx, x: CGFloat(w) - 180 * scale, yTop: footerTop - 44 * scale, w: 140 * scale, h: 32 * scale, totalH: CGFloat(bodyH), color: .systemBlue, radius: 8 * scale)
        drawText(bCtx, "+ 添加模型", x: CGFloat(w) - 150 * scale, yTop: footerTop - 36 * scale, totalH: CGFloat(bodyH), size: 13 * scale, weight: .semibold, color: .white)
        drawText(bCtx, "暂未为 Antigravity 添加第三方模型", x: CGFloat(w) / 2 - 120 * scale, yTop: footerTop + 50 * scale, totalH: CGFloat(bodyH), size: 13 * scale, color: NSColor(calibratedWhite: 0.42, alpha: 1))
        let bodyImg = bCtx.makeImage()!

        let scene = RenderedScene(width: w, viewportHeight: vpH, stickyTop: headerH, stickyBottom: 0, contentHeight: bodyH, bodyImage: bodyImg, headerImage: headerImg, footerImage: nil, scale: scale)
        let scrollPath = [0, 4, 10, 18, 28, 42, 60, 84, 112, 146, 186, 232, 284, 340, 400, 470, 550, 640, 740, 850, 960, 1080, 1200, scene.maxScrollY].filter { $0 <= scene.maxScrollY }
        let (engine, results) = try runSequence(scene: scene, scrollYs: scrollPath)
        let pausedSteps = results.enumerated().filter { $0.element.status == .pausedLostOverlap }.map { scrollPath[$0.offset + 1] }
        try expect(pausedSteps.isEmpty, "Unexpected pausedLostOverlap on 30fps smooth AI Center scroll at y=\(pausedSteps), stickyTop=\(engine.stickyTop), diag=\(String(describing: engine.lastDiagnostics))")
        try expect(engine.stickyTop >= 220 && engine.stickyTop <= 270, "Expected sticky header ~260px, got \(engine.stickyTop)")
        let outCG = engine.composeFinalImage(logicalWidth: CGFloat(w) / scale)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let truth = try scene.groundTruth()
        let diff = try meanPixelDiff(outCG, truth)
        try expect(diff < 0.002, "AI Center 30fps smooth scroll diff too high: \(diff)")
        print("PASS: AI Center 1792x1447 odd-height 30fps smooth scroll (stickyHeader=\(engine.stickyTop)px, pauses=0, diff=\(String(format: "%.6f", diff)))")
    }

    private static func testSidebarDocumentWithRepeatingTable() throws {
        // 复现用户截图中 WPS/Word 左侧固定「目录」栏（约 25% 宽）+ 右侧结构化重复表格（多列内容重复、
        // 仅字段名与编号不同，且右侧带内嵌滚动条和浮动 + 按钮）。
        let w = 1200
        let vpH = 600
        let sidebarW = 300
        let bodyH = 1480
        let sidebarBg = NSColor(calibratedWhite: 0.975, alpha: 1)

        // 生成右侧文档表格正文（宽度 1200，左侧 300 预留给固定目录栏）
        let bCtx = try makeContext(width: w, height: bodyH)
        fillRectTop(bCtx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(bodyH), totalH: CGFloat(bodyH), color: .white)
        let fields = [
            ("4.1", "depositAmountMax", "预存金最大值"),
            ("4.2", "depositAmountMin", "预存金最小值"),
            ("4.3", "lowConsumptionMax", "抵消金额最大值"),
            ("4.4", "lowConsumptionMin", "抵消金额最小值"),
            ("4.5", "agreementPeriodMax", "协议期最大值"),
            ("4.6", "agreementPeriodMin", "协议期最小值"),
            ("4.7", "monthlyFeeMax", "月费最大值"),
            ("4.8", "monthlyFeeMin", "月费最小值"),
            ("4.9", "discountRateMax", "折扣率最大值"),
            ("4.10", "discountRateMin", "折扣率最小值"),
        ]
        let rowH: CGFloat = 140
        for (idx, f) in fields.enumerated() {
            let yTop = CGFloat(24 + idx * Int(rowH))
            let tx: CGFloat = CGFloat(sidebarW + 40)
            let tw: CGFloat = CGFloat(w - sidebarW - 96)
            strokeRectTop(bCtx, x: tx, yTop: yTop, w: tw, h: rowH, totalH: CGFloat(bodyH), color: NSColor(calibratedWhite: 0.35, alpha: 1), lineWidth: 1.5)
            drawText(bCtx, f.0, x: tx + 14, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 15, weight: .medium, color: .black)
            drawText(bCtx, f.1, x: tx + 80, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 15, color: .black)
            drawText(bCtx, "String", x: tx + 290, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 15, color: .black)
            drawText(bCtx, "V5", x: tx + 380, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 15, color: .black)
            drawText(bCtx, "否", x: tx + 440, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 15, color: .black)
            drawText(bCtx, f.2, x: tx + 500, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 14, color: .black)
            drawText(bCtx, "1、小于等于 \(f.1)", x: tx + 620, yTop: yTop + 18, totalH: CGFloat(bodyH), size: 13, color: .black)
            drawText(bCtx, "单位：元", x: tx + 620, yTop: yTop + 52, totalH: CGFloat(bodyH), size: 13, color: .black)
            drawText(bCtx, "2、默认值是0", x: tx + 620, yTop: yTop + 86, totalH: CGFloat(bodyH), size: 13, color: .black)
        }
        let bodyImg = bCtx.makeImage()!

        // 生成固定左侧「目录」栏图像
        let sCtx = try makeContext(width: sidebarW, height: vpH)
        fillRectTop(sCtx, x: 0, yTop: 0, w: CGFloat(sidebarW), h: CGFloat(vpH), totalH: CGFloat(vpH), color: sidebarBg)
        drawText(sCtx, "目录", x: 20, yTop: 18, totalH: CGFloat(vpH), size: 18, weight: .semibold, color: NSColor(calibratedWhite: 0.15, alpha: 1))
        let toc = ["1 引言", "1.1 文档目的", "1.2 项目背景", "2 需求概述", "2.1 功能需求", "3 功能模块设计", "4 接口设计", "4.1 接口规范", "4.2 号码查询", "4.3 号码选号"]
        for (i, item) in toc.enumerated() {
            drawText(sCtx, item, x: item.contains(".") ? 38 : 22, yTop: CGFloat(68 + i * 38), totalH: CGFloat(vpH), size: 13, color: NSColor(calibratedWhite: 0.25, alpha: 1))
        }
        fillRectTop(sCtx, x: CGFloat(sidebarW - 1), yTop: 0, w: 1, h: CGFloat(vpH), totalH: CGFloat(vpH), color: NSColor(calibratedWhite: 0.85, alpha: 1))
        let sidebarImg = sCtx.makeImage()!

        func makeSidebarFrame(scrollY: Int) throws -> LongScreenshotPixelBuffer {
            let ctx = try makeContext(width: w, height: vpH)
            fillRectTop(ctx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(vpH), totalH: CGFloat(vpH), color: .white)
            let clamped = max(0, min(bodyH - vpH, scrollY))
            if let slice = bodyImg.cropping(to: CGRect(x: 0, y: clamped, width: w, height: vpH)) {
                ctx.draw(slice, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(vpH)))
            }
            // 叠加固定左侧目录栏
            ctx.draw(sidebarImg, in: CGRect(x: 0, y: 0, width: CGFloat(sidebarW), height: CGFloat(vpH)))
            // 叠加右侧移动中的滚动条滑块
            let thumbY = 20 + (CGFloat(clamped) / CGFloat(bodyH - vpH)) * CGFloat(vpH - 120)
            fillRectTop(ctx, x: CGFloat(w - 10), yTop: thumbY, w: 6, h: 80, totalH: CGFloat(vpH), color: NSColor(calibratedWhite: 0.60, alpha: 0.8), radius: 3)
            guard let cg = ctx.makeImage(), let buf = LongScreenshotPixelBuffer(cgImage: cg, scale: 1) else {
                throw RegressionFailure(description: "Failed to render sidebar table frame at \(scrollY)")
            }
            return buf
        }

        let maxScroll = bodyH - vpH
        let steps = [0, 70, 140, 210, 280, 350, 420, 490, 560, 630, 700, 770, 840, maxScroll]
        let engine = LongScreenshotSessionEngine(initialFrame: try makeSidebarFrame(scrollY: 0), scale: 1)
        var pausedAt: [Int] = []
        for (idx, sy) in steps.dropFirst().enumerated() {
            let res = engine.process(frame: try makeSidebarFrame(scrollY: sy), timestamp: Double(idx + 1) * 0.08)
            if res.status == .pausedLostOverlap { pausedAt.append(sy) }
        }
        try expect(pausedAt.isEmpty, "Unexpected pause on WPS sidebar repeating table at \(pausedAt), stickyLeft=\(engine.stickyLeft), diag=\(String(describing: engine.lastDiagnostics))")
        try expect(engine.stickyLeft >= 250 && engine.stickyLeft <= 350, "Expected fixed left sidebar ~300-340px (incl. gutter), got stickyLeft=\(engine.stickyLeft)")
        let outCG = engine.composeFinalImage(logicalWidth: CGFloat(w))!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        try expect(outCG.height == bodyH, "Expected stitched table height \(bodyH), got \(outCG.height)")

        // 验证右侧正文区域与真实表格高度一致且无重复/错拼；左侧目录栏在首帧下方不再重复出现。
        let outBuf = LongScreenshotPixelBuffer(cgImage: outCG)!
        let bodyBuf = LongScreenshotPixelBuffer(cgImage: bodyImg)!
        var bodyDiffSum = 0
        var bodySamples = 0
        for y in stride(from: 0, to: bodyH, by: 2) {
            for x in stride(from: sidebarW + 40, to: w - 24, by: 2) {
                let oi = outBuf.pixelOffset(x: x, y: y)
                let bi = bodyBuf.pixelOffset(x: x, y: y)
                bodyDiffSum += abs(Int(outBuf.bytes[oi]) - Int(bodyBuf.bytes[bi]))
                    + abs(Int(outBuf.bytes[oi + 1]) - Int(bodyBuf.bytes[bi + 1]))
                    + abs(Int(outBuf.bytes[oi + 2]) - Int(bodyBuf.bytes[bi + 2]))
                bodySamples += 1
            }
        }
        let bodyDiff = Double(bodyDiffSum) / Double(bodySamples * 3 * 255)
        try expect(bodyDiff < 0.005, "Right repeating table diff too high: \(bodyDiff)")
        try expect(outBuf.isFlatBlankBand(rowStart: vpH + 10, rowEnd: bodyH - 10) || {
            var nonBg = 0
            var total = 0
            for y in stride(from: vpH + 20, to: bodyH - 20, by: 4) {
                for x in stride(from: 20, to: sidebarW - 20, by: 4) {
                    let i = outBuf.pixelOffset(x: x, y: y)
                    if outBuf.bytes[i] < 230 || outBuf.bytes[i + 1] < 230 || outBuf.bytes[i + 2] < 230 { nonBg += 1 }
                    total += 1
                }
            }
            return total > 0 && Double(nonBg) / Double(total) < 0.01
        }(), "Left directory sidebar repeated below the first frame!")
        print("PASS: WPS/Word fixed left sidebar + repeating table (stickyLeft=\(engine.stickyLeft)px, bodyDiff=\(String(format: "%.6f", bodyDiff)))")
    }

    private static func testCardToCardMisStitchRejected() throws {
        // 构造两张版式完全相同、但账号名称/额度圆环不同的单卡片帧（模拟无真实重叠时误把卡片 B 当成卡片 A）。
        func singleCardFrame(name: String, email: String, plan: String, quota: CGFloat, label: String, color: NSColor, yOffset: CGFloat) throws -> LongScreenshotPixelBuffer {
            let w = 1592, h = 1120, scale: CGFloat = 2
            let ctx = try makeContext(width: w, height: h)
            fillRectTop(ctx, x: 0, yTop: 0, w: CGFloat(w), h: CGFloat(h), totalH: CGFloat(h), color: NSColor(calibratedWhite: 0.96, alpha: 1))
            let cardW = CGFloat(w) - 48 * scale
            let cardH = 260 * scale
            fillRectTop(ctx, x: 24 * scale, yTop: yOffset, w: cardW, h: cardH, totalH: CGFloat(h), color: .white, radius: 14 * scale)
            strokeRectTop(ctx, x: 24 * scale, yTop: yOffset, w: cardW, h: cardH, totalH: CGFloat(h), color: NSColor(calibratedWhite: 0.87, alpha: 1), lineWidth: 1 * scale, radius: 14 * scale)
            drawText(ctx, name, x: 48 * scale, yTop: yOffset + 26 * scale, totalH: CGFloat(h), size: 19 * scale, weight: .bold, color: NSColor(calibratedWhite: 0.10, alpha: 1))
            drawText(ctx, email, x: 48 * scale, yTop: yOffset + 60 * scale, totalH: CGFloat(h), size: 13 * scale, color: NSColor(calibratedWhite: 0.42, alpha: 1))
            drawText(ctx, plan, x: 48 * scale, yTop: yOffset + 96 * scale, totalH: CGFloat(h), size: 13 * scale, weight: .medium, color: color)
            drawQuotaRing(ctx, centerX: CGFloat(w) - 120 * scale, centerYTop: yOffset + 130 * scale, radius: 52 * scale, totalH: CGFloat(h), fraction: quota, color: color, label: label, scale: scale)
            guard let img = ctx.makeImage(), let buf = LongScreenshotPixelBuffer(cgImage: img, scale: scale) else {
                throw RegressionFailure(description: "Failed to build synthetic card frame")
            }
            return buf
        }
        let frameA = try singleCardFrame(name: "主账号 Alpha", email: "alpha@example.invalid", plan: "Ultra · 每月重置", quota: 0.86, label: "86%", color: .systemGreen, yOffset: 300)
        let frameB = try singleCardFrame(name: "测试账号 Beta", email: "beta@example.invalid", plan: "Pro · 每周重置", quota: 0.41, label: "41%", color: .systemOrange, yOffset: 120)
        let match = LongScreenshotAlignmentMatcher.match(previous: frameA, next: frameB, stickyTop: 0, stickyBottom: 0)
        try expect(match == nil, "Identical-layout card jump MUST be rejected, got \(String(describing: match))")
        print("PASS: Card-to-card mis-stitch strictly rejected")
    }

    private static func testNaturalScrollBackAndResume() throws {
        let scene = try makeAICenterScene(scale: 1)
        let path = [0, 120, 240, 360, 240, 100, 0, 140, 290, 420, 520, scene.maxScrollY]
        let (engine, results) = try runSequence(scene: scene, scrollYs: path)
        try expect(results[3].status == .reviewingBack, "Expected reviewingBack when scrolling up")
        try expect(results[4].status == .reviewingBack, "Expected reviewingBack when continuing up")
        let outCG = engine.composeFinalImage(logicalWidth: 796)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let truth = try scene.groundTruth()
        let diff = try meanPixelDiff(outCG, truth)
        try expect(diff < 0.002, "Scroll-back resume corrupted output, diff=\(diff)")
        print("PASS: Natural upward scroll-back and resume past frontier (diff=\(String(format: "%.6f", diff)))")
    }

    private static func testFastScrollLostOverlapAndRecovery() throws {
        let scene = try makeWebpageScene()
        let path = [0, 140, 280, 820, 620, 340, 480, 640, scene.maxScrollY]
        let (engine, results) = try runSequence(scene: scene, scrollYs: path)
        try expect(results[2].status == .pausedLostOverlap, "Expected pausedLostOverlap on huge jump, got \(results.map(\.status))")
        try expect(results[4].status == .capturing, "Expected auto-recovery after scrolling back into overlap, got \(results.map(\.status))")
        let outCG = engine.composeFinalImage(logicalWidth: 720)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let truth = try scene.groundTruth()
        let diff = try meanPixelDiff(outCG, truth)
        try expect(diff < 0.002, "Fast-scroll recovery diff too high: \(diff)")
        print("PASS: Fast-scroll pause and automatic scroll-back recovery (diff=\(String(format: "%.6f", diff)))")
    }

    private static func testRubberBandBounce() throws {
        let scene = try makeWebpageScene()
        let baseSteps = stride(from: 0, through: scene.maxScrollY, by: 160).map { $0 } + [scene.maxScrollY]
        let (engine, _) = try runSequence(scene: scene, scrollYs: baseSteps)
        let beforeH = engine.totalPixelHeight
        let overscroll = try scene.frame(scrollY: scene.maxScrollY + 42)
        let r1 = engine.process(frame: overscroll, timestamp: 10.0)
        try expect(r1.status == .capturing, "Overscroll should not crash")
        let bouncedBack = try scene.frame(scrollY: scene.maxScrollY)
        let r2 = engine.process(frame: bouncedBack, timestamp: 10.18)
        try expect(r2.status == .capturing, "Bounce back should return to capturing")
        try expect(engine.totalPixelHeight == beforeH, "Rubber-band blank overscroll was not rolled back: \(engine.totalPixelHeight) vs \(beforeH)")
        print("PASS: Bottom rubber-band blank bounce rolled back cleanly")
    }

    private static func testLocalAnimationResilience() throws {
        let scene = try makeAICenterScene(scale: 1)
        let f0 = try scene.frame(scrollY: 0, spinnerPhase: 0)
        let engine = LongScreenshotSessionEngine(initialFrame: f0, scale: 1)
        let f0Spin = try scene.frame(scrollY: 0, spinnerPhase: 3)
        let rSpin = engine.process(frame: f0Spin, timestamp: 0.1)
        try expect(!rSpin.didAppend && rSpin.status == .capturing, "Local spinner animation caused false append or pause")
        let f1Spin = try scene.frame(scrollY: 130, spinnerPhase: 6)
        let rScroll = engine.process(frame: f1Spin, timestamp: 0.2)
        try expect(rScroll.didAppend && rScroll.status == .capturing, "Local animation prevented valid scroll stitch")
        print("PASS: Local page animation ignored while stationary and tolerated while scrolling")
    }

    private static func testDiverseScenes() throws {
        // 1. Webpage
        let web = try makeWebpageScene()
        let (webEngine, _) = try runSequence(scene: web, scrollYs: stride(from: 0, through: web.maxScrollY, by: 160).map { $0 } + [web.maxScrollY])
        let webDiff = try meanPixelDiff(webEngine.composeFinalImage(logicalWidth: 720)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, web.groundTruth())
        try expect(webEngine.stickyTop > 40 && webDiff < 0.002, "Webpage stitch failed: stickyTop=\(webEngine.stickyTop), diff=\(webDiff)")

        // 2. Chat log (sticky top header + sticky bottom input bar)
        let chat = try makeChatScene()
        let (chatEngine, _) = try runSequence(scene: chat, scrollYs: stride(from: 0, through: chat.maxScrollY, by: 140).map { $0 } + [chat.maxScrollY])
        let chatDiff = try meanPixelDiff(chatEngine.composeFinalImage(logicalWidth: 680)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, chat.groundTruth())
        try expect(chatEngine.stickyTop > 40 && chatEngine.stickyBottom > 40 && chatDiff < 0.002, "Chat stitch failed: stickyTop=\(chatEngine.stickyTop), stickyBottom=\(chatEngine.stickyBottom), diff=\(chatDiff)")

        // 3. Code editor
        let code = try makeCodeEditorScene()
        let (codeEngine, _) = try runSequence(scene: code, scrollYs: stride(from: 0, through: code.maxScrollY, by: 150).map { $0 } + [code.maxScrollY])
        let codeDiff = try meanPixelDiff(codeEngine.composeFinalImage(logicalWidth: 700)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, code.groundTruth())
        try expect(codeDiff < 0.002, "Code editor stitch failed: diff=\(codeDiff)")

        // 4. Repeating table with unique IDs
        let table = try makeRepeatingTableScene(identicalRows: false)
        let (tableEngine, _) = try runSequence(scene: table, scrollYs: stride(from: 0, through: table.maxScrollY, by: 138).map { $0 } + [table.maxScrollY])
        let tableDiff = try meanPixelDiff(tableEngine.composeFinalImage(logicalWidth: 680)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!, table.groundTruth())
        try expect(tableDiff < 0.002, "Unique-ID repeating table stitch failed: diff=\(tableDiff)")

        // 5. 100% identical periodic table MUST be rejected or treated as stationary (never append duplicate non-zero shift)
        let periodic = try makeRepeatingTableScene(identicalRows: true)
        let p0 = try periodic.frame(scrollY: 0)
        let p1 = try periodic.frame(scrollY: 92)
        let pMatch = LongScreenshotAlignmentMatcher.match(previous: p0, next: p1, stickyTop: 0, stickyBottom: 0)
        try expect(pMatch == nil || pMatch?.shiftPixels == 0, "100% identical periodic rows must not match a non-zero shift, got \(String(describing: pMatch))")

        // 6. Low-texture document
        let doc = try makeLowTextureDocScene()
        let docSteps = stride(from: 0, through: doc.maxScrollY, by: 150).map { $0 } + [doc.maxScrollY]
        let (docEngine, docResults) = try runSequence(scene: doc, scrollYs: docSteps)
        let docOut = docEngine.composeFinalImage(logicalWidth: 680)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let docTruth = try doc.groundTruth()
        if docOut.width != docTruth.width || docOut.height != docTruth.height {
            throw RegressionFailure(description: "Low-texture doc size mismatch: got \(docOut.width)x\(docOut.height), expected \(docTruth.width)x\(docTruth.height), stickyTop=\(docEngine.stickyTop), stickyBottom=\(docEngine.stickyBottom), statuses=\(docResults.map(\.status)), heights=\(docResults.map { Int($0.totalPixelSize.height) })")
        }
        let docDiff = try meanPixelDiff(docOut, docTruth)
        try expect(docDiff < 0.002, "Low-texture doc stitch failed: diff=\(docDiff)")

        print("PASS: Webpage, Chat (sticky header+footer), Code, Repeating Table (unique + periodic reject), Low-texture Doc")
    }

    private static func testGestureGroupedUndo() throws {
        let scene = try makeCodeEditorScene()
        let scrollYs = [0, 80, 160, 240, 320]
        // Burst 1: t=0.08, 0.16; Burst 2 (>0.38s gap): t=0.90, 0.98
        let timestamps: [TimeInterval] = [0.0, 0.08, 0.16, 0.90, 0.98]
        let (engine, _) = try runSequence(scene: scene, scrollYs: scrollYs, timestamps: timestamps)
        let hAfterBurst2 = engine.totalPixelHeight
        let u1 = engine.undoLastBatch()
        try expect(u1.didUndo, "First undo should succeed")
        try expect(engine.totalPixelHeight < hAfterBurst2 && engine.totalPixelHeight == 440 + 160, "First undo should revert entire burst 2, got \(engine.totalPixelHeight)")
        let u2 = engine.undoLastBatch()
        try expect(u2.didUndo && engine.totalPixelHeight == 440, "Second undo should revert entire burst 1, got \(engine.totalPixelHeight)")
        let next = engine.process(frame: try scene.frame(scrollY: 120), timestamp: 1.5)
        try expect(next.didAppend && engine.totalPixelHeight == 560, "Scroll after undo should resume cleanly")
        print("PASS: Gesture-grouped undo rolls back entire scroll sections")
    }

    private static func testMemoryBudgetAndRetinaConsistency() throws {
        let scene = try makeCodeEditorScene()
        var ys: [Int] = []
        for i in stride(from: 0, through: scene.maxScrollY, by: 50) { ys.append(i) }
        let (engine, _) = try runSequence(scene: scene, scrollYs: ys)
        try expect(engine.recentFramesCountForTesting <= LongScreenshotSessionEngine.maxRecentFrames, "recentFrames exceeded cap: \(engine.recentFramesCountForTesting)")

        // Trigger pixel limit cap explicitly
        let limited = LongScreenshotSessionEngine(initialFrame: try scene.frame(scrollY: 0), scale: 1, maxTotalPixels: 700 * 500)
        let limRes = limited.process(frame: try scene.frame(scrollY: 140), timestamp: 0.2)
        try expect(limRes.status == .reachedLimit, "Expected reachedLimit when exceeding maxTotalPixels")

        // Verify 1x and 2x Retina aspect ratios match ScreenshotPresentationLayout
        let ai2x = try makeAICenterScene(scale: 2)
        let (e2, _) = try runSequence(scene: ai2x, scrollYs: [0, 180, 360, ai2x.maxScrollY])
        let img2 = e2.composeFinalImage(logicalWidth: 796)!
        let disp = ScreenshotPresentationLayout.displayedSize(
            selectionRect: CGRect(x: 100, y: 100, width: 796, height: 560),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            imageSize: img2.size
        )
        let imgRatio = img2.size.height / img2.size.width
        let dispRatio = disp.height / disp.width
        try expect(abs(imgRatio - dispRatio) < 0.005, "Annotation display ratio drifted: \(imgRatio) vs \(dispRatio)")
        print("PASS: Bounded recentFrames (\(engine.recentFramesCountForTesting)), pixel cap, and Retina aspect consistency")
    }

    private static func testOverlayClearanceAndPanelLayout() throws {
        try expect(LongCaptureOverlayLayout.cornerInteriorClearance >= 1.5, "Blue corner stroke too close to selection edge: \(LongCaptureOverlayLayout.cornerInteriorClearance)")

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rightLayout = LongCapturePanelLayout.placePanels(selectionRect: CGRect(x: 200, y: 200, width: 700, height: 500), visibleFrame: screen)
        try expect(rightLayout.previewFrame.minX >= 900, "Preview should sit outside selection on the right")
        try expect(!rightLayout.previewFrame.intersects(rightLayout.controlsFrame), "Preview overlapped controls")

        let leftLayout = LongCapturePanelLayout.placePanels(selectionRect: CGRect(x: 680, y: 200, width: 740, height: 500), visibleFrame: screen)
        try expect(leftLayout.previewFrame.maxX <= 680, "Preview should fall back to left outside selection")
        try expect(!leftLayout.previewFrame.intersects(leftLayout.controlsFrame), "Left preview overlapped controls")

        let tightLayout = LongCapturePanelLayout.placePanels(selectionRect: CGRect(x: 60, y: 120, width: 1320, height: 700), visibleFrame: screen)
        try expect(screen.contains(tightLayout.previewFrame) && screen.contains(tightLayout.controlsFrame), "Fallback panels must stay inside visibleFrame")
        print("PASS: Exterior corner clearance (\(LongCaptureOverlayLayout.cornerInteriorClearance)pt) and non-overlapping panel placement")
    }
}
