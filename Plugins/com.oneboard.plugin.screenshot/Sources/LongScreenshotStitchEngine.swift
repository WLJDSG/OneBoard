import AppKit
import CoreGraphics
import CoreVideo
import Foundation

// MARK: - Canonical Pixel Buffer

/// 帧缓冲区统一采用 top-left 原点、8-bit BGRA（`premultipliedFirst | byteOrder32Little`）紧凑布局，
/// 与 `kCVPixelFormatType_32BGRA` 零通道交换对齐，并预计算行梯度与低分辨率粗定位缓冲。
final class LongScreenshotPixelBuffer: @unchecked Sendable {
    static let bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    let width: Int
    let height: Int
    let bytesPerRow: Int
    let scale: CGFloat
    let xLeft: Int
    let xRight: Int
    let bytes: [UInt8]
    let rowHGrad: [Float]
    let rowVGrad: [Float]
    let coarseW: Int
    let coarseH: Int
    let coarseRGB: [UInt8]
    let colorSpace: CGColorSpace

    init?(
        width: Int,
        height: Int,
        bytes: [UInt8],
        scale: CGFloat = 1,
        colorSpace: CGColorSpace? = nil
    ) {
        guard width >= 16, height >= 32 else { return nil }
        let bpr = width * 4
        guard bytes.count == bpr * height else { return nil }
        let resolvedScale = max(0.5, scale)
        let left = max(2, Int(Double(width) * 0.02))
        let right = max(left + 8, width - max(2, Int(min(Double(width) * 0.06, 28.0 * Double(resolvedScale)))))
        let cs = (colorSpace?.model == .rgb ? colorSpace : nil) ?? CGColorSpaceCreateDeviceRGB()

        self.width = width
        self.height = height
        self.bytesPerRow = bpr
        self.scale = resolvedScale
        self.xLeft = left
        self.xRight = min(width, right)
        self.bytes = bytes
        self.colorSpace = cs

        let activeW = max(1, self.xRight - self.xLeft)
        let cW = min(activeW, 256)
        let cH = min(height, 360)
        self.coarseW = cW
        self.coarseH = cH

        var hGrad = [Float](repeating: 0, count: height)
        var vGrad = [Float](repeating: 0, count: height)
        var cRGB = [UInt8](repeating: 0, count: cW * cH * 3)

        bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            let gradStep = max(1, activeW / 160)
            for y in 0..<height {
                let rowOff = y * bpr
                let prevRowOff = y > 0 ? (y - 1) * bpr : rowOff
                var sumH: Int = 0
                var sumV: Int = 0
                var cnt: Int = 0
                var x = left
                while x < right - 1 {
                    let i = rowOff + x * 4
                    let ir = i + 4
                    let dH = abs(Int(base[i]) - Int(base[ir]))
                        + abs(Int(base[i + 1]) - Int(base[ir + 1]))
                        + abs(Int(base[i + 2]) - Int(base[ir + 2]))
                    sumH += dH
                    if y > 0 {
                        let iu = prevRowOff + x * 4
                        let dV = abs(Int(base[i]) - Int(base[iu]))
                            + abs(Int(base[i + 1]) - Int(base[iu + 1]))
                            + abs(Int(base[i + 2]) - Int(base[iu + 2]))
                        sumV += dV
                    }
                    cnt += 1
                    x += gradStep
                }
                if cnt > 0 {
                    let denom = Float(cnt * 3 * 255)
                    hGrad[y] = Float(sumH) / denom
                    vGrad[y] = Float(sumV) / denom
                }
            }

            // 生成低分辨率 RGB 粗定位图（仅覆盖 [xLeft ..< xRight]，避开右侧滚动条）。
            for cy in 0..<cH {
                let sy = min(height - 1, (cy * height) / cH)
                let rowOff = sy * bpr
                for cx in 0..<cW {
                    let sx = min(width - 1, left + (cx * activeW) / cW)
                    let si = rowOff + sx * 4
                    let di = (cy * cW + cx) * 3
                    cRGB[di] = base[si + 2]     // R
                    cRGB[di + 1] = base[si + 1] // G
                    cRGB[di + 2] = base[si]     // B
                }
            }
        }

        self.rowHGrad = hGrad
        self.rowVGrad = vGrad
        self.coarseRGB = cRGB
    }

    convenience init?(cgImage: CGImage, scale: CGFloat = 1) {
        let w = cgImage.width
        let h = cgImage.height
        guard w >= 16, h >= 32 else { return nil }
        let bpr = w * 4
        var storage = [UInt8](repeating: 0, count: bpr * h)
        let cs = (cgImage.colorSpace?.model == .rgb ? cgImage.colorSpace : nil) ?? CGColorSpaceCreateDeviceRGB()
        let ok = storage.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bpr,
                      space: cs,
                      bitmapInfo: Self.bitmapInfo
                  ) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, bytes: storage, scale: scale, colorSpace: cs)
    }

    convenience init?(cvPixelBuffer: CVPixelBuffer, scale: CGFloat = 1, colorSpace: CGColorSpace? = nil) {
        guard CVPixelBufferGetPixelFormatType(cvPixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        let w = CVPixelBufferGetWidth(cvPixelBuffer)
        let h = CVPixelBufferGetHeight(cvPixelBuffer)
        guard w >= 16, h >= 32 else { return nil }
        CVPixelBufferLockBaseAddress(cvPixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(cvPixelBuffer, .readOnly) }
        guard let srcBase = CVPixelBufferGetBaseAddress(cvPixelBuffer) else { return nil }
        let srcBPR = CVPixelBufferGetBytesPerRow(cvPixelBuffer)
        let dstBPR = w * 4
        guard srcBPR >= dstBPR else { return nil }
        var storage = [UInt8](repeating: 0, count: dstBPR * h)
        storage.withUnsafeMutableBytes { dstRaw in
            guard let dstPtr = dstRaw.baseAddress else { return }
            if srcBPR == dstBPR {
                memcpy(dstPtr, srcBase, dstBPR * h)
            } else {
                for y in 0..<h {
                    memcpy(dstPtr.advanced(by: y * dstBPR), srcBase.advanced(by: y * srcBPR), dstBPR)
                }
            }
        }
        self.init(width: w, height: h, bytes: storage, scale: scale, colorSpace: colorSpace)
    }

    @inline(__always)
    func pixelOffset(x: Int, y: Int) -> Int {
        y * bytesPerRow + x * 4
    }

    /// 切出完全独立的像素条带，不持有原整帧内存引用。
    func makeTightStripCGImage(rowStart: Int, rowEnd: Int) -> CGImage? {
        let r0 = max(0, min(height, rowStart))
        let r1 = max(r0, min(height, rowEnd))
        let stripH = r1 - r0
        guard stripH > 0 else { return nil }
        let startByte = r0 * bytesPerRow
        let endByte = r1 * bytesPerRow
        let sliceData = bytes.withUnsafeBufferPointer { buf -> Data in
            guard let base = buf.baseAddress else { return Data() }
            return Data(bytes: base.advanced(by: startByte), count: endByte - startByte)
        }
        guard sliceData.count == stripH * bytesPerRow,
              let provider = CGDataProvider(data: sliceData as CFData) else { return nil }
        return CGImage(
            width: width,
            height: stripH,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    /// 生成紧凑预览条带（用于实时侧栏增量缓存）。
    func makeDownsampledStripCGImage(rowStart: Int, rowEnd: Int, targetWidth: Int) -> CGImage? {
        let r0 = max(0, min(height, rowStart))
        let r1 = max(r0, min(height, rowEnd))
        let stripH = r1 - r0
        guard stripH > 0, targetWidth > 0 else { return nil }
        guard let fullStrip = makeTightStripCGImage(rowStart: r0, rowEnd: r1) else { return nil }
        if width <= targetWidth { return fullStrip }
        let ratio = CGFloat(targetWidth) / CGFloat(width)
        let outH = max(1, Int((CGFloat(stripH) * ratio).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: Self.bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(fullStrip, in: CGRect(x: 0, y: 0, width: targetWidth, height: outH))
        return ctx.makeImage()
    }

    func rowHasTexture(_ y: Int, threshold: Float = 0.004) -> Bool {
        guard y >= 0 && y < height else { return false }
        return (rowHGrad[y] + rowVGrad[y]) > threshold
    }

    /// 判断某一段行是否几乎纯色空白（用于识别底部橡皮筋回弹空白带）。
    func isFlatBlankBand(rowStart: Int, rowEnd: Int) -> Bool {
        let r0 = max(0, min(height, rowStart))
        let r1 = max(r0, min(height, rowEnd))
        guard r1 > r0 else { return true }
        // 跳过边界前 2 行，避免页面底边与回弹背景色之间的单条交界线干扰空白判定。
        let innerStart = r1 - r0 > 6 ? r0 + 2 : r0
        let activeW = max(1, xRight - xLeft)
        let stepX = max(1, activeW / 48)
        let stepY = max(1, (r1 - innerStart) / 24)
        var refB = 0, refG = 0, refR = 0
        var hasRef = false
        var texturedRows = 0
        var diffPixels = 0
        var totalPixels = 0
        bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var y = innerStart
            while y < r1 {
                if rowHGrad[y] > 0.012 || rowVGrad[y] > 0.012 {
                    texturedRows += 1
                }
                let rowOff = y * bytesPerRow
                var x = xLeft
                while x < xRight {
                    let i = rowOff + x * 4
                    let b = Int(base[i])
                    let g = Int(base[i + 1])
                    let r = Int(base[i + 2])
                    if !hasRef {
                        refB = b; refG = g; refR = r; hasRef = true
                    } else if abs(b - refB) + abs(g - refG) + abs(r - refR) > 18 {
                        diffPixels += 1
                    }
                    totalPixels += 1
                    x += stepX
                }
                y += stepY
            }
        }
        guard totalPixels > 0 else { return true }
        return texturedRows == 0 && (Double(diffPixels) / Double(totalPixels)) < 0.02
    }
}

// MARK: - Sticky Region Detector

enum LongScreenshotStickyDetector {
    struct Detection: Equatable, Sendable {
        let top: Int
        let bottom: Int
        let left: Int
        let right: Int

        init(top: Int = 0, bottom: Int = 0, left: Int = 0, right: Int = 0) {
            self.top = top
            self.bottom = bottom
            self.left = left
            self.right = right
        }
    }

    static func detect(
        previous: LongScreenshotPixelBuffer,
        current: LongScreenshotPixelBuffer,
        currentStickyTop: Int,
        currentStickyBottom: Int,
        currentStickyLeft: Int = 0,
        currentStickyRight: Int = 0
    ) -> Detection {
        let w = previous.width
        let h = previous.height
        guard w == current.width, h == current.height, h >= 64 else {
            return Detection(top: currentStickyTop, bottom: currentStickyBottom, left: currentStickyLeft, right: currentStickyRight)
        }

        let activeW = max(1, previous.xRight - previous.xLeft)
        let colStep = max(1, activeW / 80)
        var rowStationary = [Bool](repeating: true, count: h)
        var changedRows = 0

        previous.bytes.withUnsafeBufferPointer { pBuf in
            current.bytes.withUnsafeBufferPointer { cBuf in
                guard let pBase = pBuf.baseAddress, let cBase = cBuf.baseAddress else { return }
                for y in 0..<h {
                    let rowOff = y * previous.bytesPerRow
                    var diffSum = 0
                    var changedCount = 0
                    var sampleCount = 0
                    var x = previous.xLeft
                    while x < previous.xRight {
                        let i = rowOff + x * 4
                        let dB = abs(Int(pBase[i]) - Int(cBase[i]))
                        let dG = abs(Int(pBase[i + 1]) - Int(cBase[i + 1]))
                        let dR = abs(Int(pBase[i + 2]) - Int(cBase[i + 2]))
                        diffSum += dB + dG + dR
                        if max(dB, max(dG, dR)) > 10 {
                            changedCount += 1
                        }
                        sampleCount += 1
                        x += colStep
                    }
                    guard sampleCount > 0 else { continue }
                    let meanDiff = Double(diffSum) / Double(sampleCount * 3 * 255)
                    let changedFrac = Double(changedCount) / Double(sampleCount)
                    let stationary = meanDiff < 0.012 && changedFrac < 0.08
                    rowStationary[y] = stationary
                    if !stationary { changedRows += 1 }
                }
            }
        }

        // 若画面几乎完全静止（例如光标闪烁或轻微局部动画），不修改已有固定区边界。
        guard changedRows >= max(6, Int(Double(h) * 0.015)) else {
            return Detection(top: currentStickyTop, bottom: currentStickyBottom, left: currentStickyLeft, right: currentStickyRight)
        }

        let minStickyHeight = max(16, Int(16.0 * previous.scale))
        let maxTop = Int(Double(h) * 0.45)
        let maxBottom = Int(Double(h) * 0.35)

        // 顶部扫描
        var firstChangedTop = 0
        var lastTexturedTop = -1
        for y in 0..<min(h, maxTop) {
            if !rowStationary[y] {
                firstChangedTop = y
                break
            }
            firstChangedTop = y + 1
            if previous.rowHasTexture(y, threshold: 0.006) && current.rowHasTexture(y, threshold: 0.006) {
                lastTexturedTop = y
            }
        }
        let proposedTop = (lastTexturedTop >= 0 && firstChangedTop >= minStickyHeight) ? firstChangedTop : 0

        // 底部扫描
        var firstChangedFromBottom = 0
        var lastTexturedFromBottom = -1
        for offset in 0..<min(h, maxBottom) {
            let y = h - 1 - offset
            if !rowStationary[y] {
                firstChangedFromBottom = offset
                break
            }
            firstChangedFromBottom = offset + 1
            if previous.rowHasTexture(y, threshold: 0.006) && current.rowHasTexture(y, threshold: 0.006) {
                lastTexturedFromBottom = offset
            }
        }
        let proposedBottom = (lastTexturedFromBottom >= 0 && firstChangedFromBottom >= minStickyHeight) ? firstChangedFromBottom : 0

        // 已有锁定边界允许随内容展开而收缩（例如可折叠页头）；未锁定时只接受有效提案。
        var nextTop = currentStickyTop > 0 ? min(currentStickyTop, proposedTop) : proposedTop
        var nextBottom = currentStickyBottom > 0 ? min(currentStickyBottom, proposedBottom) : proposedBottom

        // 保障正文视口仍保留足够高度。
        if h - nextTop - nextBottom < max(64, Int(Double(h) * 0.35)) {
            nextTop = 0
            nextBottom = 0
        }

        // 左右固定侧栏检测（如 Word/WPS 左侧目录栏、右侧批注栏）。
        let vpTop = nextTop
        let vpBottom = h - nextBottom
        let vpH = vpBottom - vpTop
        var nextLeft = currentStickyLeft
        var nextRight = currentStickyRight
        if w >= 240 && vpH >= 64 {
            let rowStep = max(1, vpH / 64)
            let bpr = previous.bytesPerRow
            let minSidebarW = max(24, Int(24.0 * previous.scale))
            let maxLeft = Int(Double(w) * 0.45)
            let maxRight = Int(Double(w) * 0.40)

            var colStationary = [Bool](repeating: true, count: w)
            var colTextured = [Bool](repeating: false, count: w)
            var changedCols = 0

            previous.bytes.withUnsafeBufferPointer { pBuf in
                current.bytes.withUnsafeBufferPointer { cBuf in
                    guard let pBase = pBuf.baseAddress, let cBase = cBuf.baseAddress else { return }
                    for x in 0..<w {
                        var diffSum = 0
                        var changedCount = 0
                        var pGradSum = 0
                        var cGradSum = 0
                        var sampleCount = 0
                        var y = vpTop
                        while y < vpBottom {
                            let i = y * bpr + x * 4
                            let dB = abs(Int(pBase[i]) - Int(cBase[i]))
                            let dG = abs(Int(pBase[i + 1]) - Int(cBase[i + 1]))
                            let dR = abs(Int(pBase[i + 2]) - Int(cBase[i + 2]))
                            diffSum += dB + dG + dR
                            if max(dB, max(dG, dR)) > 10 {
                                changedCount += 1
                            }
                            if y > vpTop {
                                let iu = (y - 1) * bpr + x * 4
                                pGradSum += abs(Int(pBase[i]) - Int(pBase[iu]))
                                    + abs(Int(pBase[i + 1]) - Int(pBase[iu + 1]))
                                    + abs(Int(pBase[i + 2]) - Int(pBase[iu + 2]))
                                cGradSum += abs(Int(cBase[i]) - Int(cBase[iu]))
                                    + abs(Int(cBase[i + 1]) - Int(cBase[iu + 1]))
                                    + abs(Int(cBase[i + 2]) - Int(cBase[iu + 2]))
                            }
                            sampleCount += 1
                            y += rowStep
                        }
                        guard sampleCount > 0 else { continue }
                        let meanDiff = Double(diffSum) / Double(sampleCount * 3 * 255)
                        let changedFrac = Double(changedCount) / Double(sampleCount)
                        let stationary = meanDiff < 0.012 && changedFrac < 0.08
                        colStationary[x] = stationary
                        if !stationary { changedCols += 1 }
                        let pTex = Double(pGradSum) / Double(sampleCount * 3 * 255)
                        let cTex = Double(cGradSum) / Double(sampleCount * 3 * 255)
                        colTextured[x] = (pTex > 0.006 && cTex > 0.006)
                    }
                }
            }

            if changedCols >= max(24, Int(Double(w) * 0.15)) {
                var firstChangedLeft = 0
                var hasLeftTexture = false
                for x in 0..<min(w, maxLeft) {
                    if !colStationary[x] {
                        firstChangedLeft = x
                        break
                    }
                    firstChangedLeft = x + 1
                    if colTextured[x] { hasLeftTexture = true }
                }
                let proposedLeft = (hasLeftTexture && firstChangedLeft >= minSidebarW) ? firstChangedLeft : 0

                var firstChangedRight = 0
                var hasRightTexture = false
                for offset in 0..<min(w, maxRight) {
                    let x = w - 1 - offset
                    if !colStationary[x] {
                        firstChangedRight = offset
                        break
                    }
                    firstChangedRight = offset + 1
                    if colTextured[x] { hasRightTexture = true }
                }
                let proposedRight = (hasRightTexture && firstChangedRight >= minSidebarW) ? firstChangedRight : 0

                nextLeft = currentStickyLeft > 0 ? min(currentStickyLeft, proposedLeft) : proposedLeft
                nextRight = currentStickyRight > 0 ? min(currentStickyRight, proposedRight) : proposedRight
                if w - nextLeft - nextRight < max(160, Int(Double(w) * 0.40)) {
                    nextLeft = 0
                    nextRight = 0
                }
            }
        }

        return Detection(top: nextTop, bottom: nextBottom, left: nextLeft, right: nextRight)
    }
}

// MARK: - Multi-Region & Pixel-Exact Alignment Matcher

struct LongScreenshotMatchResult: Equatable, Sendable {
    let shiftPixels: Int
    let foregroundMAE: Double
    let meanBlockNCC: Double
    let agreedBlocks: Int
    let informativeBlocks: Int
    let runnerUpMargin: Double
    let confidence: Double
}

struct LongScreenshotMatchDiagnostics: Sendable {
    let bestShift: Int?
    let bestForegroundMAE: Double
    let bestMeanBlockNCC: Double
    let agreedBlocks: Int
    let informativeBlocks: Int
    let runnerUpScore: Double?
    let rejectionReason: String?
}

enum LongScreenshotAlignmentMatcher {
    private struct BlockMetrics {
        let fgCount: Int
        let fgMAE: Double
        let fgMismatchRatio: Double
        let ncc: Double
        let localShiftOK: Bool
    }

    static func match(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        stickyTop: Int,
        stickyBottom: Int,
        stickyLeft: Int = 0,
        stickyRight: Int = 0,
        allowUpward: Bool = true
    ) -> LongScreenshotMatchResult? {
        let (result, _) = matchWithDiagnostics(
            previous: previous,
            next: next,
            stickyTop: stickyTop,
            stickyBottom: stickyBottom,
            stickyLeft: stickyLeft,
            stickyRight: stickyRight,
            allowUpward: allowUpward
        )
        return result
    }

    static func matchWithDiagnostics(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        stickyTop: Int,
        stickyBottom: Int,
        stickyLeft: Int = 0,
        stickyRight: Int = 0,
        allowUpward: Bool = true
    ) -> (LongScreenshotMatchResult?, LongScreenshotMatchDiagnostics) {
        let w = previous.width
        let h = previous.height
        guard w == next.width, h == next.height else {
            return (nil, LongScreenshotMatchDiagnostics(bestShift: nil, bestForegroundMAE: 1, bestMeanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0, runnerUpScore: nil, rejectionReason: "size_mismatch"))
        }

        let vpTop = max(0, stickyTop)
        let vpBottom = min(h, h - max(0, stickyBottom))
        let vpHeight = vpBottom - vpTop
        guard vpHeight >= 48 else {
            return (nil, LongScreenshotMatchDiagnostics(bestShift: nil, bestForegroundMAE: 1, bestMeanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0, runnerUpScore: nil, rejectionReason: "viewport_too_short"))
        }

        let rawLeft = max(previous.xLeft, stickyLeft)
        let rawRight = min(previous.xRight, w - max(0, stickyRight))
        let matchXLeft = rawRight - rawLeft >= 48 ? rawLeft : previous.xLeft
        let matchXRight = rawRight - rawLeft >= 48 ? rawRight : previous.xRight

        let minOverlap = max(48, Int(Double(vpHeight) * 0.22))
        let maxDownShift = min(vpHeight - minOverlap, Int(Double(vpHeight) * 0.78))
        let maxUpShift = allowUpward ? min(vpHeight - minOverlap, Int(Double(vpHeight) * 0.72)) : 0
        guard maxDownShift >= 0 else {
            return (nil, LongScreenshotMatchDiagnostics(bestShift: nil, bestForegroundMAE: 1, bestMeanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0, runnerUpScore: nil, rejectionReason: "no_shift_range"))
        }

        // 先检测静止（shift == 0），避免局部动画/光标闪烁触发虚假非零位移。
        let stationaryCheck = evaluateCandidate(
            previous: previous,
            next: next,
            shift: 0,
            vpTop: vpTop,
            vpBottom: vpBottom,
            matchXLeft: matchXLeft,
            matchXRight: matchXRight,
            checkLocalShift: false
        )
        if stationaryCheck.informativeBlocks >= 1,
           Double(stationaryCheck.agreedBlocks) / Double(stationaryCheck.informativeBlocks) >= 0.75,
           stationaryCheck.foregroundMAE < 0.018,
           stationaryCheck.meanBlockNCC > 0.94 {
            let res = LongScreenshotMatchResult(
                shiftPixels: 0,
                foregroundMAE: stationaryCheck.foregroundMAE,
                meanBlockNCC: stationaryCheck.meanBlockNCC,
                agreedBlocks: stationaryCheck.agreedBlocks,
                informativeBlocks: stationaryCheck.informativeBlocks,
                runnerUpMargin: 1.0,
                confidence: 1.0
            )
            return (res, LongScreenshotMatchDiagnostics(bestShift: 0, bestForegroundMAE: res.foregroundMAE, bestMeanBlockNCC: res.meanBlockNCC, agreedBlocks: res.agreedBlocks, informativeBlocks: res.informativeBlocks, runnerUpScore: nil, rejectionReason: nil))
        }

        // Stage 1: 低分辨率粗定位（步长 2 提速并局部精修），收集最多 6 个明显谷底候选。
        let coarseCandidates = findCoarseCandidates(
            previous: previous,
            next: next,
            vpTop: vpTop,
            vpBottom: vpBottom,
            matchXLeft: matchXLeft,
            matchXRight: matchXRight,
            minShift: -maxUpShift,
            maxShift: maxDownShift
        )

        // Stage 2: 原始分辨率像素级精对齐（并显式补扫 0 附近小位移，防止 30fps 平滑小步滚动被粗定位合并）。
        let refineRadius = max(3, Int(ceil(Double(h) / Double(previous.coarseH))) + 2)
        var refined: [(shift: Int, score: Double)] = []
        let activeW = max(1, matchXRight - matchXLeft)
        let fineColStep = max(1, activeW / 80)
        let refinedMinSep = max(6, Int(Double(vpHeight) * 0.01))

        func insertRefined(shift: Int, score: Double) {
            guard score.isFinite else { return }
            if let existingIdx = refined.firstIndex(where: { abs($0.shift - shift) <= refinedMinSep }) {
                if score < refined[existingIdx].score {
                    refined[existingIdx] = (shift, score)
                }
            } else {
                refined.append((shift, score))
            }
        }

        func refineWindow(lo: Int, hi: Int) {
            guard lo <= hi else { return }
            var localBestShift = lo
            var localBestScore = Double.infinity
            if hi - lo > 6 {
                var s = lo
                while s <= hi {
                    if let sc = fastFullResScore(previous: previous, next: next, shift: s, vpTop: vpTop, vpBottom: vpBottom, matchXLeft: matchXLeft, matchXRight: matchXRight, colStep: fineColStep) {
                        if sc < localBestScore {
                            localBestScore = sc
                            localBestShift = s
                        }
                    }
                    s += 2
                }
            }
            let rLo = max(lo, localBestShift - 2)
            let rHi = min(hi, localBestShift + 2)
            for s in rLo...rHi {
                if let sc = fastFullResScore(previous: previous, next: next, shift: s, vpTop: vpTop, vpBottom: vpBottom, matchXLeft: matchXLeft, matchXRight: matchXRight, colStep: fineColStep) {
                    if sc < localBestScore {
                        localBestScore = sc
                        localBestShift = s
                    }
                }
            }
            insertRefined(shift: localBestShift, score: localBestScore)
        }

        for coarseShift in coarseCandidates {
            let lo = max(-maxUpShift, coarseShift - refineRadius)
            let hi = min(maxDownShift, coarseShift + refineRadius)
            refineWindow(lo: lo, hi: hi)
        }

        // 补扫小位移向下 [1 ... 48] 与向上 [-32 ... -1]，确保 30fps 平滑滚动首帧能准确命中。
        if maxDownShift >= 1 {
            let smallHi = min(maxDownShift, 48)
            var bestSmallShift = 1
            var bestSmallScore = Double.infinity
            var s = 1
            while s <= smallHi {
                if let sc = fastFullResScore(previous: previous, next: next, shift: s, vpTop: vpTop, vpBottom: vpBottom, matchXLeft: matchXLeft, matchXRight: matchXRight, colStep: fineColStep) {
                    if sc < bestSmallScore {
                        bestSmallScore = sc
                        bestSmallShift = s
                    }
                }
                s += 4
            }
            refineWindow(lo: max(1, bestSmallShift - 4), hi: min(smallHi, bestSmallShift + 4))
        }
        if allowUpward && maxUpShift >= 1 {
            let smallLo = -min(maxUpShift, 32)
            var bestSmallShift = -1
            var bestSmallScore = Double.infinity
            var s = smallLo
            while s <= -1 {
                if let sc = fastFullResScore(previous: previous, next: next, shift: s, vpTop: vpTop, vpBottom: vpBottom, matchXLeft: matchXLeft, matchXRight: matchXRight, colStep: fineColStep) {
                    if sc < bestSmallScore {
                        bestSmallScore = sc
                        bestSmallShift = s
                    }
                }
                s += 4
            }
            refineWindow(lo: max(smallLo, bestSmallShift - 4), hi: min(-1, bestSmallShift + 4))
        }

        // 确保 shift == 0 在竞争者列表里（如有必要）。
        if !refined.contains(where: { abs($0.shift) <= 3 }),
           let sc0 = fastFullResScore(previous: previous, next: next, shift: 0, vpTop: vpTop, vpBottom: vpBottom, matchXLeft: matchXLeft, matchXRight: matchXRight, colStep: fineColStep) {
            refined.append((0, sc0))
        }

        refined.sort { $0.score < $1.score }
        guard let firstCandidate = refined.first else {
            return (nil, LongScreenshotMatchDiagnostics(bestShift: nil, bestForegroundMAE: 1, bestMeanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0, runnerUpScore: nil, rejectionReason: "no_coarse_candidates"))
        }

        let separation = max(12, Int(Double(vpHeight) * 0.03))
        var candidatesToTest: [(shift: Int, score: Double)] = [firstCandidate]
        for cand in refined.dropFirst() where cand.shift != 0 {
            if abs(cand.shift - firstCandidate.shift) > refinedMinSep {
                candidatesToTest.append(cand)
                if candidatesToTest.count >= 2 { break }
            }
        }
        var lastFailureDiag: LongScreenshotMatchDiagnostics?

        for topCandidate in candidatesToTest {
            let runnerUp = refined.first { $0.shift != topCandidate.shift && abs($0.shift - topCandidate.shift) > separation }
            let eval = evaluateCandidate(
                previous: previous,
                next: next,
                shift: topCandidate.shift,
                vpTop: vpTop,
                vpBottom: vpBottom,
                matchXLeft: matchXLeft,
                matchXRight: matchXRight,
                checkLocalShift: topCandidate.shift != 0
            )

            let diagBase = { (reason: String?) in
                LongScreenshotMatchDiagnostics(
                    bestShift: topCandidate.shift,
                    bestForegroundMAE: eval.foregroundMAE,
                    bestMeanBlockNCC: eval.meanBlockNCC,
                    agreedBlocks: eval.agreedBlocks,
                    informativeBlocks: eval.informativeBlocks,
                    runnerUpScore: runnerUp?.score,
                    rejectionReason: reason
                )
            }

            // 0 位移复核
            if topCandidate.shift == 0 {
                if eval.informativeBlocks >= 1,
                   Double(eval.agreedBlocks) / Double(eval.informativeBlocks) >= 0.70,
                   eval.foregroundMAE < 0.024,
                   eval.meanBlockNCC > 0.90 {
                    let res = LongScreenshotMatchResult(
                        shiftPixels: 0,
                        foregroundMAE: eval.foregroundMAE,
                        meanBlockNCC: eval.meanBlockNCC,
                        agreedBlocks: eval.agreedBlocks,
                        informativeBlocks: eval.informativeBlocks,
                        runnerUpMargin: runnerUp.map { max(0, $0.score - topCandidate.score) } ?? 1.0,
                        confidence: 0.98
                    )
                    return (res, diagBase(nil))
                }
                lastFailureDiag = diagBase("stationary_rejected")
                continue
            }

            // Stage 3a: 信息块数量与共识校验（容忍内嵌滚动条/浮钮占用的局部块）
            guard eval.informativeBlocks >= 1 else {
                lastFailureDiag = diagBase("no_informative_blocks")
                continue
            }
            let runnerMargin = runnerUp.map { $0.score - topCandidate.score } ?? 1.0
            if eval.informativeBlocks >= 3 {
                let required = max(2, Int(ceil(Double(eval.informativeBlocks) * 0.65)))
                guard eval.agreedBlocks >= required else {
                    lastFailureDiag = diagBase("block_consensus_failed")
                    continue
                }
            } else if eval.informativeBlocks == 2 {
                guard eval.agreedBlocks == 2 else {
                    lastFailureDiag = diagBase("two_block_consensus_failed")
                    continue
                }
            } else {
                guard eval.agreedBlocks == 1,
                      eval.foregroundMAE < 0.022,
                      eval.meanBlockNCC > 0.95,
                      runnerMargin > 0.030 else {
                    lastFailureDiag = diagBase("single_block_insufficient_confidence")
                    continue
                }
            }

            // Stage 3b: 全局前景误差与相关度校验（兼顾真实 Retina 亚像素抗锯齿）
            guard eval.foregroundMAE < 0.052, eval.meanBlockNCC > 0.83 else {
                lastFailureDiag = diagBase("global_fg_or_ncc_failed")
                continue
            }

            // Stage 3c: 局部条带尾部校验（专门拦截同版式卡片不同文字/数字）
            if !passesPatchTailCheck(previous: previous, next: next, shift: topCandidate.shift, vpTop: vpTop, vpBottom: vpBottom, matchXLeft: matchXLeft, matchXRight: matchXRight) {
                lastFailureDiag = diagBase("patch_tail_failed")
                continue
            }

            // Stage 3d: 基于前景指标复核周期性/歧义候选（允许结构化重复表格，拒绝真正无区分度的周期误拼）
            if let runner = runnerUp {
                let exactUniqueMatch = eval.foregroundMAE < 0.004
                    && eval.meanBlockNCC > 0.99
                    && eval.agreedBlocks == eval.informativeBlocks
                    && runner.score > topCandidate.score + 0.004
                if !exactUniqueMatch && runner.score < 0.08 && runner.score < topCandidate.score * 1.45 + 0.012 {
                    let runnerEval = evaluateCandidate(
                        previous: previous,
                        next: next,
                        shift: runner.shift,
                        vpTop: vpTop,
                        vpBottom: vpBottom,
                        matchXLeft: matchXLeft,
                        matchXRight: matchXRight,
                        checkLocalShift: false
                    )
                    let runnerAlsoStrong = runnerEval.informativeBlocks > 0
                        && runnerEval.foregroundMAE < max(0.055, eval.foregroundMAE * 1.8 + 0.015)
                        && runnerEval.meanBlockNCC > eval.meanBlockNCC - 0.08
                        && runnerEval.agreedBlocks >= max(1, eval.agreedBlocks - 1)
                    if runnerAlsoStrong {
                        lastFailureDiag = diagBase("ambiguous_runner_up")
                        continue
                    }
                }
            }

            // 基于前景指标对比静止帧（避免大面积白底把 shift=0 的整帧 SAD 稀释成误拒绝）。
            if stationaryCheck.informativeBlocks > 0
                && stationaryCheck.foregroundMAE < eval.foregroundMAE * 1.25 + 0.006
                && stationaryCheck.meanBlockNCC > eval.meanBlockNCC - 0.05 {
                lastFailureDiag = diagBase("too_close_to_stationary")
                continue
            }

            let fgConf = max(0, min(1, 1.0 - eval.foregroundMAE / 0.06))
            let nccConf = max(0, min(1, (eval.meanBlockNCC - 0.72) / 0.28))
            let consensusConf = Double(eval.agreedBlocks) / Double(max(1, eval.informativeBlocks))
            let confidence = max(0, min(1, 0.35 * fgConf + 0.35 * nccConf + 0.30 * consensusConf))

            let result = LongScreenshotMatchResult(
                shiftPixels: topCandidate.shift,
                foregroundMAE: eval.foregroundMAE,
                meanBlockNCC: eval.meanBlockNCC,
                agreedBlocks: eval.agreedBlocks,
                informativeBlocks: eval.informativeBlocks,
                runnerUpMargin: runnerMargin,
                confidence: confidence
            )
            return (result, diagBase(nil))
        }

        return (nil, lastFailureDiag ?? LongScreenshotMatchDiagnostics(bestShift: firstCandidate.shift, bestForegroundMAE: 1, bestMeanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0, runnerUpScore: nil, rejectionReason: "all_candidates_rejected"))
    }

    private static func findCoarseCandidates(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        vpTop: Int,
        vpBottom: Int,
        matchXLeft: Int,
        matchXRight: Int,
        minShift: Int,
        maxShift: Int
    ) -> [Int] {
        let h = previous.height
        let cW = previous.coarseW
        let cH = previous.coarseH
        let cVpTop = max(0, (vpTop * cH) / h)
        let cVpBottom = min(cH, (vpBottom * cH + h - 1) / h)
        let cVpH = cVpBottom - cVpTop
        guard cVpH >= 12 else { return [0] }

        let activeFullW = max(1, previous.xRight - previous.xLeft)
        let cXLeft = max(0, min(cW - 1, ((matchXLeft - previous.xLeft) * cW) / activeFullW))
        let cXRight = max(cXLeft + 1, min(cW, ((matchXRight - previous.xLeft) * cW + activeFullW - 1) / activeFullW))

        let cMinShift = (minShift * cH) / h
        let cMaxShift = (maxShift * cH) / h
        let colStep = max(1, (cXRight - cXLeft) / 48)

        // 预计算 coarse 行是否有细节，减少纯白背景淹没文字特征。
        var rowActive = [Bool](repeating: false, count: cH)
        var activeCount = 0
        previous.coarseRGB.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for cy in cVpTop..<cVpBottom {
                var sum = 0
                var sq = 0
                var cnt = 0
                let rowOff = cy * cW * 3
                var cx = cXLeft
                while cx < cXRight {
                    let i = rowOff + cx * 3
                    let luma = (Int(base[i]) + Int(base[i + 1]) + Int(base[i + 2])) / 3
                    sum += luma
                    sq += luma * luma
                    cnt += 1
                    cx += colStep
                }
                if cnt > 0 {
                    let mean = Double(sum) / Double(cnt)
                    let variance = Double(sq) / Double(cnt) - mean * mean
                    if variance > 16.0 {
                        rowActive[cy] = true
                        activeCount += 1
                    }
                }
            }
        }

        var scores: [(shift: Int, score: Double)] = []
        scores.reserveCapacity(max(1, (cMaxShift - cMinShift) / 2 + 2))

        previous.coarseRGB.withUnsafeBufferPointer { pBuf in
            next.coarseRGB.withUnsafeBufferPointer { nBuf in
                guard let pBase = pBuf.baseAddress, let nBase = nBuf.baseAddress else { return }
                func scoreCoarse(_ cs: Int) -> Double? {
                    let pStart = max(cVpTop, cVpTop + cs)
                    let pEnd = min(cVpBottom, cVpBottom + cs)
                    let overlapH = pEnd - pStart
                    if overlapH < 8 { return nil }
                    let rowStep = max(1, overlapH / 80)
                    var errDetail = 0
                    var cntDetail = 0
                    var errAll = 0
                    var cntAll = 0
                    var py = pStart
                    while py < pEnd {
                        let ny = py - cs
                        let pRow = py * cW * 3
                        let nRow = ny * cW * 3
                        var rowDiff = 0
                        var rowCnt = 0
                        var cx = cXLeft
                        while cx < cXRight {
                            let pi = pRow + cx * 3
                            let ni = nRow + cx * 3
                            rowDiff += abs(Int(pBase[pi]) - Int(nBase[ni]))
                                + abs(Int(pBase[pi + 1]) - Int(nBase[ni + 1]))
                                + abs(Int(pBase[pi + 2]) - Int(nBase[ni + 2]))
                            rowCnt += 1
                            cx += colStep
                        }
                        if rowActive[py] {
                            errDetail += rowDiff
                            cntDetail += rowCnt
                        }
                        errAll += rowDiff
                        cntAll += rowCnt
                        py += rowStep
                    }
                    let useDetail = activeCount >= 4 && cntDetail >= 24
                    let denom = useDetail ? Double(cntDetail * 3 * 255) : Double(cntAll * 3 * 255)
                    guard denom > 0 else { return nil }
                    return Double(useDetail ? errDetail : errAll) / denom
                }

                // 步长 2 快速扫全范围，再对每个局部谷底做 ±2 粗空间精修（提速约 2×）。
                var coarseScan: [(shift: Int, score: Double)] = []
                var cs = cMinShift
                while cs <= cMaxShift {
                    if let sc = scoreCoarse(cs) {
                        coarseScan.append((cs, sc))
                    }
                    cs += 2
                }
                if cMaxShift % 2 != cMinShift % 2, let sc = scoreCoarse(cMaxShift) {
                    coarseScan.append((cMaxShift, sc))
                }
                guard !coarseScan.isEmpty else { return }

                for idx in coarseScan.indices {
                    let s = coarseScan[idx].score
                    let leftOK = idx == 0 || s <= coarseScan[idx - 1].score
                    let rightOK = idx == coarseScan.count - 1 || s <= coarseScan[idx + 1].score
                    if leftOK && rightOK {
                        let base = coarseScan[idx].shift
                        var bestCS = base
                        var bestSC = s
                        for d in max(cMinShift, base - 2)...min(cMaxShift, base + 2) where d != base {
                            if let sc = scoreCoarse(d), sc < bestSC {
                                bestSC = sc
                                bestCS = d
                            }
                        }
                        scores.append((bestCS, bestSC))
                    }
                }
                if scores.isEmpty {
                    scores = coarseScan
                }
            }
        }

        guard !scores.isEmpty else { return [0] }
        let minSep = max(6, cVpH / 20)
        scores.sort { $0.score < $1.score }

        var selected: [Int] = []
        for p in scores {
            if selected.allSatisfy({ abs($0 - p.shift) >= minSep }) {
                selected.append(p.shift)
                if selected.count >= 6 { break }
            }
        }
        if !selected.contains(0), minShift <= 0, maxShift >= 0 {
            selected.append(0)
        }
        return selected.map { cs in
            let full = (cs * h) / cH
            return max(minShift, min(maxShift, full))
        }
    }

    private static func fastFullResScore(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        shift: Int,
        vpTop: Int,
        vpBottom: Int,
        matchXLeft: Int,
        matchXRight: Int,
        colStep: Int
    ) -> Double? {
        let pStart = max(vpTop, vpTop + shift)
        let pEnd = min(vpBottom, vpBottom + shift)
        let overlapH = pEnd - pStart
        guard overlapH >= 16 else { return nil }
        let rowStep = max(1, overlapH / 120)
        let bpr = previous.bytesPerRow
        var errDetail = 0
        var cntDetail = 0
        var errAll = 0
        var cntAll = 0

        previous.bytes.withUnsafeBufferPointer { pBuf in
            next.bytes.withUnsafeBufferPointer { nBuf in
                guard let pBase = pBuf.baseAddress, let nBase = nBuf.baseAddress else { return }
                var py = pStart
                while py < pEnd {
                    let ny = py - shift
                    let pRow = py * bpr
                    let nRow = ny * bpr
                    let isDetail = (previous.rowHGrad[py] + previous.rowVGrad[py]) > 0.005
                        || (next.rowHGrad[ny] + next.rowVGrad[ny]) > 0.005
                    var rowDiff = 0
                    var rowCnt = 0
                    var x = matchXLeft
                    while x < matchXRight {
                        let i = x * 4
                        let pi = pRow + i
                        let ni = nRow + i
                        rowDiff += abs(Int(pBase[pi]) - Int(nBase[ni]))
                            + abs(Int(pBase[pi + 1]) - Int(nBase[ni + 1]))
                            + abs(Int(pBase[pi + 2]) - Int(nBase[ni + 2]))
                        rowCnt += 1
                        x += colStep
                    }
                    errAll += rowDiff
                    cntAll += rowCnt
                    if isDetail {
                        errDetail += rowDiff
                        cntDetail += rowCnt
                    }
                    py += rowStep
                }
            }
        }

        let useDetail = cntDetail >= 48
        let denom = useDetail ? Double(cntDetail * 3 * 255) : Double(cntAll * 3 * 255)
        guard denom > 0 else { return nil }
        return Double(useDetail ? errDetail : errAll) / denom
    }

    private struct CandidateEvaluation {
        let foregroundMAE: Double
        let meanBlockNCC: Double
        let agreedBlocks: Int
        let informativeBlocks: Int
    }

    private static func evaluateCandidate(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        shift: Int,
        vpTop: Int,
        vpBottom: Int,
        matchXLeft: Int,
        matchXRight: Int,
        checkLocalShift: Bool
    ) -> CandidateEvaluation {
        let pStart = max(vpTop, vpTop + shift)
        let pEnd = min(vpBottom, vpBottom + shift)
        let overlapH = pEnd - pStart
        guard overlapH >= 16 else {
            return CandidateEvaluation(foregroundMAE: 1, meanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0)
        }

        let rows = overlapH >= 180 ? 3 : 2
        let cols = 3
        let activeW = matchXRight - matchXLeft

        var informative = 0
        var agreed = 0
        var weightedFgMAE = 0.0
        var totalFgWeight = 0
        var nccSum = 0.0

        for r in 0..<rows {
            let bp0 = pStart + (r * overlapH) / rows
            let bp1 = pStart + ((r + 1) * overlapH) / rows
            for c in 0..<cols {
                let bx0 = matchXLeft + (c * activeW) / cols
                let bx1 = matchXLeft + ((c + 1) * activeW) / cols
                guard let metrics = evaluateBlock(
                    previous: previous,
                    next: next,
                    shift: shift,
                    vpTop: vpTop,
                    vpBottom: vpBottom,
                    pY0: bp0,
                    pY1: bp1,
                    x0: bx0,
                    x1: bx1,
                    checkLocalShift: checkLocalShift
                ) else { continue }

                informative += 1
                weightedFgMAE += metrics.fgMAE * Double(metrics.fgCount)
                totalFgWeight += metrics.fgCount
                nccSum += metrics.ncc
                if metrics.fgMAE < 0.058 && metrics.fgMismatchRatio < 0.18 && metrics.ncc > 0.82 && metrics.localShiftOK {
                    agreed += 1
                }
            }
        }

        guard informative > 0, totalFgWeight > 0 else {
            return CandidateEvaluation(foregroundMAE: 1, meanBlockNCC: 0, agreedBlocks: 0, informativeBlocks: 0)
        }
        return CandidateEvaluation(
            foregroundMAE: weightedFgMAE / Double(totalFgWeight),
            meanBlockNCC: nccSum / Double(informative),
            agreedBlocks: agreed,
            informativeBlocks: informative
        )
    }

    private static func evaluateBlock(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        shift: Int,
        vpTop: Int,
        vpBottom: Int,
        pY0: Int,
        pY1: Int,
        x0: Int,
        x1: Int,
        checkLocalShift: Bool
    ) -> BlockMetrics? {
        let bw = x1 - x0
        let bh = pY1 - pY0
        guard bw >= 8, bh >= 8 else { return nil }
        let stepX = max(1, bw / 48)
        let stepY = max(1, bh / 48)
        let bpr = previous.bytesPerRow

        var fgCount = 0
        var totalSamples = 0
        var fgDiffSum = 0.0
        var fgMismatch = 0

        var sumL = 0.0, sumR = 0.0
        var sumLL = 0.0, sumRR = 0.0, sumLR = 0.0

        previous.bytes.withUnsafeBufferPointer { pBuf in
            next.bytes.withUnsafeBufferPointer { nBuf in
                guard let pBase = pBuf.baseAddress, let nBase = nBuf.baseAddress else { return }
                var py = pY0
                while py < pY1 {
                    let ny = py - shift
                    let pRow = py * bpr
                    let nRow = ny * bpr
                    let pRowU = max(0, py - 1) * bpr
                    let nRowU = max(0, ny - 1) * bpr
                    var x = x0
                    while x < x1 {
                        let i = x * 4
                        let pi = pRow + i
                        let ni = nRow + i

                        let pb = Int(pBase[pi]), pg = Int(pBase[pi + 1]), pr = Int(pBase[pi + 2])
                        let nb = Int(nBase[ni]), ng = Int(nBase[ni + 1]), nr = Int(nBase[ni + 2])

                        let pLuma = 0.114 * Double(pb) + 0.587 * Double(pg) + 0.299 * Double(pr)
                        let nLuma = 0.114 * Double(nb) + 0.587 * Double(ng) + 0.299 * Double(nr)
                        sumL += pLuma; sumR += nLuma
                        sumLL += pLuma * pLuma; sumRR += nLuma * nLuma; sumLR += pLuma * nLuma
                        totalSamples += 1

                        let rx = min(x1 - 1, x + 1) * 4
                        let pGrad = max(
                            abs(pb - Int(pBase[pRow + rx])) + abs(pg - Int(pBase[pRow + rx + 1])) + abs(pr - Int(pBase[pRow + rx + 2])),
                            abs(pb - Int(pBase[pRowU + i])) + abs(pg - Int(pBase[pRowU + i + 1])) + abs(pr - Int(pBase[pRowU + i + 2]))
                        )
                        let nGrad = max(
                            abs(nb - Int(nBase[nRow + rx])) + abs(ng - Int(nBase[nRow + rx + 1])) + abs(nr - Int(nBase[nRow + rx + 2])),
                            abs(nb - Int(nBase[nRowU + i])) + abs(ng - Int(nBase[nRowU + i + 1])) + abs(nr - Int(nBase[nRowU + i + 2]))
                        )

                        if pGrad > 22 || nGrad > 22 {
                            let dB = abs(pb - nb)
                            let dG = abs(pg - ng)
                            let dR = abs(pr - nr)
                            fgDiffSum += Double(dB + dG + dR) / (3.0 * 255.0)
                            if max(dB, max(dG, dR)) > 24 {
                                fgMismatch += 1
                            }
                            fgCount += 1
                        }
                        x += stepX
                    }
                    py += stepY
                }
            }
        }

        guard totalSamples >= 16 else { return nil }
        let n = Double(totalSamples)
        let meanL = sumL / n
        let meanR = sumR / n
        let varL = max(0, sumLL / n - meanL * meanL)
        let varR = max(0, sumRR / n - meanR * meanR)
        let stdL = sqrt(varL) / 255.0
        let stdR = sqrt(varR) / 255.0
        let fgRatio = Double(fgCount) / n

        // 跳过纯背景/无纹理区块。
        guard fgCount >= 8, fgRatio >= 0.008, max(stdL, stdR) > 0.015 else {
            return nil
        }

        let fgMAE = fgDiffSum / Double(fgCount)
        let fgMismatchRatio = Double(fgMismatch) / Double(fgCount)
        let denom = sqrt(varL * varR)
        let ncc: Double
        if denom > 1e-4 {
            let cov = sumLR / n - meanL * meanR
            ncc = cov / denom
        } else {
            ncc = 0
        }

        var localShiftOK = true
        if checkLocalShift {
            // 先显式计算 ds == 0 的误差；只有远端位移（|ds| > 2）显著优于 ds == 0 才判不一致，
            // 避免白底并列最小误差被从 -6 开始的循环误判为 -6。
            let lStepX = max(1, bw / 32)
            let lStepY = max(1, bh / 32)
            let bpr = previous.bytesPerRow
            var errAtZero = Double.infinity
            var bestFarErr = Double.infinity
            previous.bytes.withUnsafeBufferPointer { pBuf in
                next.bytes.withUnsafeBufferPointer { nBuf in
                    guard let pBase = pBuf.baseAddress, let nBase = nBuf.baseAddress else { return }
                    func blockErr(ds: Int) -> Double? {
                        let cand = shift + ds
                        var err = 0
                        var cnt = 0
                        var py = pY0
                        while py < pY1 {
                            let ny = py - cand
                            if py >= vpTop && py < vpBottom && ny >= vpTop && ny < vpBottom {
                                let pRow = py * bpr
                                let nRow = ny * bpr
                                var x = x0
                                while x < x1 {
                                    let i = x * 4
                                    let pi = pRow + i
                                    let ni = nRow + i
                                    err += abs(Int(pBase[pi]) - Int(nBase[ni]))
                                        + abs(Int(pBase[pi + 1]) - Int(nBase[ni + 1]))
                                        + abs(Int(pBase[pi + 2]) - Int(nBase[ni + 2]))
                                    cnt += 1
                                    x += lStepX
                                }
                            }
                            py += lStepY
                        }
                        return cnt >= 12 ? Double(err) / Double(cnt) : nil
                    }
                    if let zErr = blockErr(ds: 0) {
                        errAtZero = zErr
                    }
                    for ds in -6...6 where abs(ds) > 2 {
                        if let meanErr = blockErr(ds: ds), meanErr < bestFarErr {
                            bestFarErr = meanErr
                        }
                    }
                }
            }
            if errAtZero.isFinite && bestFarErr.isFinite && bestFarErr < errAtZero * 0.72 - 1.5 {
                localShiftOK = false
            }
        }

        return BlockMetrics(
            fgCount: fgCount,
            fgMAE: fgMAE,
            fgMismatchRatio: fgMismatchRatio,
            ncc: ncc,
            localShiftOK: localShiftOK
        )
    }

    private static func passesPatchTailCheck(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        shift: Int,
        vpTop: Int,
        vpBottom: Int,
        matchXLeft: Int,
        matchXRight: Int
    ) -> Bool {
        let pStart = max(vpTop, vpTop + shift)
        let pEnd = min(vpBottom, vpBottom + shift)
        let overlapH = pEnd - pStart
        guard overlapH >= 48 else { return true }
        let bandCount = min(8, max(3, overlapH / 40))
        var informativePatches = 0
        var failingPatches = 0

        for b in 0..<bandCount {
            let py0 = pStart + (b * overlapH) / bandCount
            let py1 = pStart + ((b + 1) * overlapH) / bandCount
            if let m = evaluateBlock(
                previous: previous,
                next: next,
                shift: shift,
                vpTop: vpTop,
                vpBottom: vpBottom,
                pY0: py0,
                pY1: py1,
                x0: matchXLeft,
                x1: matchXRight,
                checkLocalShift: false
            ) {
                informativePatches += 1
                if m.fgMAE > 0.075 || m.ncc < 0.78 {
                    failingPatches += 1
                }
            }
        }
        guard informativePatches >= 3 else { return true }
        return Double(failingPatches) / Double(informativePatches) <= 0.25
    }
}

// MARK: - Content-Aware Seam Finder

enum LongScreenshotSeamFinder {
    /// 在 `next` 坐标系中挑选变化最小、避开文字/图标/圆环的安全横向接缝。
    static func bestSeamRow(
        frontier: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        shift: Int,
        vpTop: Int,
        vpBottom: Int,
        frontierTailStartY: Int,
        stickyLeft: Int = 0,
        stickyRight: Int = 0
    ) -> Int {
        let overlapStart = max(vpTop, frontierTailStartY - shift)
        let overlapEnd = min(vpBottom - 1, vpBottom - shift)
        guard overlapEnd > overlapStart else {
            return max(vpTop, min(vpBottom, overlapStart))
        }

        let span = overlapEnd - overlapStart
        let edgePad = min(span / 5, max(8, Int(10.0 * frontier.scale)))
        let seamMin = overlapStart + edgePad <= overlapEnd - edgePad ? overlapStart + edgePad : overlapStart
        let seamMax = overlapStart + edgePad <= overlapEnd - edgePad ? overlapEnd - edgePad : overlapEnd
        let mid = (seamMin + seamMax) / 2
        let halfSpan = max(1, (seamMax - seamMin) / 2)
        let rawL = max(frontier.xLeft, stickyLeft)
        let rawR = min(frontier.xRight, frontier.width - max(0, stickyRight))
        let seamXLeft = rawR - rawL >= 48 ? rawL : frontier.xLeft
        let seamXRight = rawR - rawL >= 48 ? rawR : frontier.xRight
        let activeW = max(1, seamXRight - seamXLeft)
        let colStep = max(1, activeW / 96)
        let bpr = frontier.bytesPerRow

        // 预计算每行帧间差异，避免在窗口平滑中重复读取像素。
        let count = seamMax - seamMin + 1
        var rowDiffs = [Double](repeating: 0, count: count)
        frontier.bytes.withUnsafeBufferPointer { fBuf in
            next.bytes.withUnsafeBufferPointer { nBuf in
                guard let fBase = fBuf.baseAddress, let nBase = nBuf.baseAddress else { return }
                for idx in 0..<count {
                    let s = seamMin + idx
                    let fy = s + shift
                    guard fy >= 0, fy < frontier.height, s >= 0, s < next.height else {
                        rowDiffs[idx] = 1
                        continue
                    }
                    let fRow = fy * bpr
                    let nRow = s * bpr
                    var diff = 0
                    var cnt = 0
                    var x = seamXLeft
                    while x < seamXRight {
                        let i = x * 4
                        diff += abs(Int(fBase[fRow + i]) - Int(nBase[nRow + i]))
                            + abs(Int(fBase[fRow + i + 1]) - Int(nBase[nRow + i + 1]))
                            + abs(Int(fBase[fRow + i + 2]) - Int(nBase[nRow + i + 2]))
                        cnt += 1
                        x += colStep
                    }
                    rowDiffs[idx] = cnt > 0 ? Double(diff) / Double(cnt * 3 * 255) : 1
                }
            }
        }

        var bestRow = mid
        var bestCost = Double.infinity

        for idx in 0..<count {
            let s = seamMin + idx
            // 平滑 3 行帧间差异
            let loD = max(0, idx - 1)
            let hiD = min(count - 1, idx + 1)
            var dSum = 0.0
            for j in loD...hiD { dSum += rowDiffs[j] }
            let diffEnergy = dSum / Double(hiD - loD + 1)

            // 局部 5 行内容纹理能量（避开文字、图标、进度圆环）
            var cSum = 0.0
            var cCnt = 0
            for dy in -2...2 {
                let ny = s + dy
                let fy = ny + shift
                if ny >= 0 && ny < next.height {
                    cSum += Double(next.rowHGrad[ny] + next.rowVGrad[ny])
                    cCnt += 1
                }
                if fy >= 0 && fy < frontier.height {
                    cSum += Double(frontier.rowHGrad[fy] + frontier.rowVGrad[fy])
                    cCnt += 1
                }
            }
            let contentEnergy = cCnt > 0 ? cSum / Double(cCnt) : 0
            let centerPenalty = 0.004 * Double(abs(s - mid)) / Double(halfSpan)
            let cost = 3.0 * diffEnergy + 1.0 * contentEnergy + centerPenalty
            if cost < bestCost {
                bestCost = cost
                bestRow = s
            }
        }

        return bestRow
    }
}

// MARK: - Session State Machine & Strip Storage

enum LongCaptureStatus: Equatable, Sendable {
    case capturing
    case reviewingBack
    case pausedLostOverlap
    case reachedLimit
}

struct LongCaptureStepResult: @unchecked Sendable {
    let status: LongCaptureStatus
    let totalPixelSize: CGSize
    let canUndoBatch: Bool
    let didAppend: Bool
    let appendSequence: Int
    let lastAddedRangeNormalized: ClosedRange<CGFloat>?
    let latestSeamPreview: NSImage?
    let latestSeamShiftPixels: Int?
    let statusMessageKey: String
    let didUndo: Bool
}

final class LongScreenshotSessionEngine: @unchecked Sendable {
    static let maxRecentFrames = 6
    static let maxUndoCheckpoints = 10
    static let defaultMaxTotalPixels = 64_000_000
    static let defaultMaxPixelHeight = 36_000
    static let defaultMaxLogicalHeight: CGFloat = 24_000
    static let batchGapSeconds: TimeInterval = 0.38
    static let rubberBandWindowSeconds: TimeInterval = 0.80

    private struct UndoCheckpoint {
        let committedBodyStripCount: Int
        let previewBodyStripCount: Int
        let frontierFrame: LongScreenshotPixelBuffer
        let frontierTailStartY: Int
        let stickyTop: Int
        let stickyBottom: Int
        let stickyLeft: Int
        let stickyRight: Int
        let headerStrip: CGImage?
        let previewHeaderStrip: CGImage?
        let maxConfirmedVirtualY: Int
        let currentVirtualY: Int
        let committedBodyHeight: Int
        let latestSeamSnapshot: CGImage?
        let lastAddedRangePixels: Range<Int>?
    }

    private struct RubberBandAnchor {
        let checkpoint: UndoCheckpoint
        let timestamp: TimeInterval
    }

    let frameWidth: Int
    let frameHeight: Int
    let scale: CGFloat
    let previewWidth: Int
    let maxTotalPixels: Int
    let maxPixelHeight: Int
    let maxLogicalHeight: CGFloat

    private(set) var status: LongCaptureStatus = .capturing
    private(set) var stickyTop: Int = 0
    private(set) var stickyBottom: Int = 0
    private(set) var stickyLeft: Int = 0
    private(set) var stickyRight: Int = 0
    private var leftSidebarFillColor: CGColor?
    private var rightSidebarFillColor: CGColor?
    private var initialFrameBuffer: LongScreenshotPixelBuffer
    private var headerStrip: CGImage?
    private var previewHeaderStrip: CGImage?
    private var committedBodyStrips: [CGImage] = []
    private var previewBodyStrips: [CGImage] = []
    private var committedBodyHeight: Int = 0
    private var frontierFrame: LongScreenshotPixelBuffer
    private var frontierTailStartY: Int = 0
    private var maxConfirmedVirtualY: Int = 0
    private var currentVirtualY: Int = 0
    private var recentFrames: [(virtualY: Int, buffer: LongScreenshotPixelBuffer)] = []
    private var lastObservedFrame: (virtualY: Int, buffer: LongScreenshotPixelBuffer)
    private var recentVelocity: [(timestamp: TimeInterval, dy: Int)] = []
    private var undoStack: [UndoCheckpoint] = []
    private var currentBatchStartHeight: Int = 0
    private var lastAppendTimestamp: TimeInterval = 0
    private var wasInterruptedBeforeNextAppend = false
    private var rubberBandAnchor: RubberBandAnchor?
    private var consecutiveMissCount: Int = 0
    private(set) var lastDiagnostics: LongScreenshotMatchDiagnostics?
    private(set) var latestSeamSnapshot: CGImage?
    private(set) var latestSeamRowInSnapshot: Int = 0
    private var lastAddedRangePixels: Range<Int>?
    private(set) var appendSequence: Int = 0

    var canUndoBatch: Bool { !undoStack.isEmpty }
    var recentFramesCountForTesting: Int { recentFrames.count }
    var committedStripCountForTesting: Int { committedBodyStrips.count }

    var totalPixelHeight: Int {
        let vpBottom = frameHeight - stickyBottom
        let frontierTail = max(0, vpBottom - frontierTailStartY)
        return (headerStrip?.height ?? 0) + committedBodyHeight + frontierTail + stickyBottom
    }

    init(
        initialFrame: LongScreenshotPixelBuffer,
        scale: CGFloat = 1,
        maxTotalPixels: Int = LongScreenshotSessionEngine.defaultMaxTotalPixels,
        maxPixelHeight: Int = LongScreenshotSessionEngine.defaultMaxPixelHeight,
        maxLogicalHeight: CGFloat = LongScreenshotSessionEngine.defaultMaxLogicalHeight
    ) {
        self.frameWidth = initialFrame.width
        self.frameHeight = initialFrame.height
        self.scale = max(0.5, scale)
        self.previewWidth = min(360, initialFrame.width)
        self.maxTotalPixels = maxTotalPixels
        self.maxPixelHeight = maxPixelHeight
        self.maxLogicalHeight = maxLogicalHeight
        self.frontierFrame = initialFrame
        self.initialFrameBuffer = initialFrame
        self.lastObservedFrame = (0, initialFrame)
        self.recentFrames = [(0, initialFrame)]
    }

    func process(frame: LongScreenshotPixelBuffer, timestamp: TimeInterval = CFAbsoluteTimeGetCurrent()) -> LongCaptureStepResult {
        guard frame.width == frameWidth, frame.height == frameHeight else {
            return makeStepResult(didAppend: false, messageKey: "请选择相同大小的窗口区域继续滚动")
        }

        // 已达上限时不再追加，等待用户完成或撤销。
        if status == .reachedLimit {
            return makeStepResult(didAppend: false, messageKey: "已达到长度上限，请点击完成")
        }

        // 即使当前处于 pausedLostOverlap，也继续探测固定页头/页脚/左右侧栏，防止因首帧误暂停导致 sticky 永远卡在 0。
        let proposedSticky = LongScreenshotStickyDetector.detect(
            previous: frontierFrame,
            current: frame,
            currentStickyTop: stickyTop,
            currentStickyBottom: stickyBottom,
            currentStickyLeft: stickyLeft,
            currentStickyRight: stickyRight
        )

        var matchAttempt: (virtualY: Int, result: LongScreenshotMatchResult)?
        var appliedSticky: (top: Int, bottom: Int, left: Int, right: Int)?

        if committedBodyStrips.isEmpty && (proposedSticky.top != stickyTop || proposedSticky.bottom != stickyBottom || proposedSticky.left != stickyLeft || proposedSticky.right != stickyRight) {
            if let attempt = findBestReferenceMatch(against: frame, stickyTop: proposedSticky.top, stickyBottom: proposedSticky.bottom, stickyLeft: proposedSticky.left, stickyRight: proposedSticky.right) {
                matchAttempt = attempt
                appliedSticky = (proposedSticky.top, proposedSticky.bottom, proposedSticky.left, proposedSticky.right)
            }
        } else if !committedBodyStrips.isEmpty && (proposedSticky.top < stickyTop || proposedSticky.bottom < stickyBottom || proposedSticky.left < stickyLeft || proposedSticky.right < stickyRight) {
            let shrunkTop = min(stickyTop, proposedSticky.top)
            let shrunkBottom = min(stickyBottom, proposedSticky.bottom)
            let shrunkLeft = min(stickyLeft, proposedSticky.left)
            let shrunkRight = min(stickyRight, proposedSticky.right)
            if let attempt = findBestReferenceMatch(against: frame, stickyTop: shrunkTop, stickyBottom: shrunkBottom, stickyLeft: shrunkLeft, stickyRight: shrunkRight) {
                matchAttempt = attempt
                appliedSticky = (shrunkTop, shrunkBottom, shrunkLeft, shrunkRight)
            }
        }

        if matchAttempt == nil {
            matchAttempt = findBestReferenceMatch(against: frame, stickyTop: stickyTop, stickyBottom: stickyBottom, stickyLeft: stickyLeft, stickyRight: stickyRight)
        }

        if let applied = appliedSticky {
            applyStickyBounds(top: applied.top, bottom: applied.bottom, left: applied.left, right: applied.right, source: frontierFrame)
        }

        guard let matched = matchAttempt else {
            let vpDiff = viewportMeanDiff(
                previous: lastObservedFrame.buffer,
                next: frame,
                vpTop: stickyTop,
                vpBottom: frameHeight - stickyBottom
            )
            if vpDiff < 0.004 {
                // 几乎无变化的微抖或光标闪烁，保持原状态不误暂停。
                return makeStepResult(
                    didAppend: false,
                    messageKey: status == .pausedLostOverlap
                        ? "请向上滚动，找到重叠内容后将自动继续"
                        : (status == .reviewingBack ? "已保留内容，向下滚动超过上次位置后继续" : "继续向下滚动")
                )
            }
            consecutiveMissCount += 1
            if vpDiff >= 0.025 || consecutiveMissCount >= 3 || status == .pausedLostOverlap {
                if status != .pausedLostOverlap {
                    status = .pausedLostOverlap
                    wasInterruptedBeforeNextAppend = true
                }
                return makeStepResult(didAppend: false, messageKey: "请向上滚动，找到重叠内容后将自动继续")
            }
            return makeStepResult(
                didAppend: false,
                messageKey: status == .reviewingBack ? "已保留内容，向下滚动超过上次位置后继续" : "继续向下滚动"
            )
        }
        consecutiveMissCount = 0

        let newVirtualY = matched.virtualY + matched.result.shiftPixels
        let deltaFromObserved = newVirtualY - lastObservedFrame.virtualY

        // 连续帧速度异常保护：当近期存在稳态小步滚动且单帧跳幅极高时，要求更高置信度。
        let vpHeight = max(1, frameHeight - stickyTop - stickyBottom)
        if status == .capturing,
           abs(matched.result.shiftPixels) > Int(Double(vpHeight) * 0.60),
           hasSteadyLowVelocity(vpHeight: vpHeight) {
            let ultraConfident = matched.result.foregroundMAE < 0.015
                && matched.result.meanBlockNCC > 0.95
                && matched.result.agreedBlocks == matched.result.informativeBlocks
            if !ultraConfident {
                status = .pausedLostOverlap
                wasInterruptedBeforeNextAppend = true
                return makeStepResult(didAppend: false, messageKey: "请向上滚动，找到重叠内容后将自动继续")
            }
        }

        // 橡皮筋底部回弹恢复：若刚追加了一段纯空白尾带且短时间内回弹回原位，则自动回滚。
        if let anchor = rubberBandAnchor {
            if timestamp - anchor.timestamp <= Self.rubberBandWindowSeconds,
               newVirtualY <= anchor.checkpoint.maxConfirmedVirtualY {
                restoreCheckpoint(anchor.checkpoint)
                rubberBandAnchor = nil
                currentVirtualY = newVirtualY
                updateObserved(virtualY: newVirtualY, buffer: frame)
                status = .capturing
                return makeStepResult(didAppend: false, messageKey: "继续向下滚动")
            } else if timestamp - anchor.timestamp > Self.rubberBandWindowSeconds {
                rubberBandAnchor = nil
            }
        }

        // 静止帧：忽略局部动画/光标闪烁。
        if matched.result.shiftPixels == 0 && newVirtualY == currentVirtualY {
            updateObserved(virtualY: newVirtualY, buffer: frame)
            if status == .pausedLostOverlap {
                status = newVirtualY < maxConfirmedVirtualY ? .reviewingBack : .capturing
            }
            return makeStepResult(
                didAppend: false,
                messageKey: status == .reviewingBack ? "已保留内容，向下滚动超过上次位置后继续" : "继续向下滚动"
            )
        }

        // 向上回滚或仍在已确认区域内回看：保留现有成图，不重复追加。
        if newVirtualY <= maxConfirmedVirtualY {
            currentVirtualY = newVirtualY
            updateObserved(virtualY: newVirtualY, buffer: frame)
            if deltaFromObserved != 0 {
                recordVelocity(timestamp: timestamp, dy: abs(deltaFromObserved))
            }
            if newVirtualY < maxConfirmedVirtualY {
                status = .reviewingBack
                return makeStepResult(didAppend: false, messageKey: "已保留内容，向下滚动超过上次位置后继续")
            } else {
                status = .capturing
                return makeStepResult(didAppend: false, messageKey: "继续向下滚动")
            }
        }

        // 超过已确认前沿：执行追加拼接。
        let appendShift = newVirtualY - maxConfirmedVirtualY
        guard appendShift > 0 else {
            currentVirtualY = newVirtualY
            updateObserved(virtualY: newVirtualY, buffer: frame)
            return makeStepResult(didAppend: false, messageKey: "继续向下滚动")
        }

        // 检查容量 / 像素上限。
        let nextTotalH = totalPixelHeight + appendShift
        let nextTotalPixels = nextTotalH * frameWidth
        if nextTotalPixels > maxTotalPixels
            || nextTotalH > maxPixelHeight
            || CGFloat(nextTotalH) / scale > maxLogicalHeight {
            status = .reachedLimit
            return makeStepResult(didAppend: false, messageKey: "已达到长度上限，请点击完成")
        }

        // 检查是否为末尾橡皮筋纯空白过滚。
        let vpBottom = frameHeight - stickyBottom
        let revealsFlatBlank = appendShift < Int(Double(vpHeight) * 0.25)
            && frame.isFlatBlankBand(rowStart: max(stickyTop, vpBottom - appendShift), rowEnd: vpBottom)

        let preCheckpoint = captureCheckpoint()
        let shouldStartNewBatch = undoStack.isEmpty
            || wasInterruptedBeforeNextAppend
            || (timestamp - lastAppendTimestamp) > Self.batchGapSeconds
            || (totalPixelHeight - currentBatchStartHeight) >= Int(Double(vpHeight) * 1.15)
        if shouldStartNewBatch {
            pushCheckpoint(preCheckpoint)
            currentBatchStartHeight = totalPixelHeight
            wasInterruptedBeforeNextAppend = false
        }

        // 提交 frontier 头部条带，并在安全横向位置接缝。
        let seamRow = LongScreenshotSeamFinder.bestSeamRow(
            frontier: frontierFrame,
            next: frame,
            shift: appendShift,
            vpTop: stickyTop,
            vpBottom: vpBottom,
            frontierTailStartY: frontierTailStartY,
            stickyLeft: stickyLeft,
            stickyRight: stickyRight
        )

        let prevTotalH = totalPixelHeight
        let commitEndInFrontier = min(vpBottom, seamRow + appendShift)
        if commitEndInFrontier > frontierTailStartY {
            if let fullStrip = frontierFrame.makeTightStripCGImage(rowStart: frontierTailStartY, rowEnd: commitEndInFrontier) {
                committedBodyStrips.append(fullStrip)
                committedBodyHeight += fullStrip.height
            }
            if let previewStrip = frontierFrame.makeDownsampledStripCGImage(
                rowStart: frontierTailStartY,
                rowEnd: commitEndInFrontier,
                targetWidth: previewWidth
            ) {
                previewBodyStrips.append(previewStrip)
            }
        }

        // 保存接缝放大快照（供侧栏检查接缝）。
        latestSeamSnapshot = makeSeamSnapshot(
            frontier: frontierFrame,
            next: frame,
            shift: appendShift,
            seamRow: seamRow,
            vpTop: stickyTop,
            vpBottom: vpBottom
        )

        frontierFrame = frame
        frontierTailStartY = seamRow
        maxConfirmedVirtualY = newVirtualY
        currentVirtualY = newVirtualY
        lastAppendTimestamp = timestamp
        appendSequence += 1
        status = .capturing

        let newTotalH = totalPixelHeight
        if newTotalH > prevTotalH {
            lastAddedRangePixels = prevTotalH..<newTotalH
        }

        if revealsFlatBlank {
            rubberBandAnchor = RubberBandAnchor(checkpoint: preCheckpoint, timestamp: timestamp)
        } else {
            rubberBandAnchor = nil
        }

        recordVelocity(timestamp: timestamp, dy: appendShift)
        updateObserved(virtualY: newVirtualY, buffer: frame)

        return makeStepResult(didAppend: true, messageKey: "继续向下滚动")
    }

    func undoLastBatch() -> LongCaptureStepResult {
        guard let checkpoint = undoStack.popLast() else {
            return makeStepResult(didAppend: false, messageKey: "继续向下滚动")
        }
        restoreCheckpoint(checkpoint)
        rubberBandAnchor = nil
        wasInterruptedBeforeNextAppend = true
        consecutiveMissCount = 0
        status = .capturing
        recentFrames = [(checkpoint.currentVirtualY, checkpoint.frontierFrame)]
        lastObservedFrame = (checkpoint.currentVirtualY, checkpoint.frontierFrame)
        return makeStepResult(didAppend: false, messageKey: "已撤销上一段，可继续向下滚动", didUndo: true)
    }

    func buildIncrementalPreview() -> NSImage? {
        let totalH = totalPixelHeight
        guard totalH > 0, frameWidth > 0 else { return nil }
        let ratio = CGFloat(previewWidth) / CGFloat(frameWidth)
        let outW = max(1, previewWidth)
        let outH = max(1, Int((CGFloat(totalH) * ratio).rounded()))

        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: frontierFrame.colorSpace,
            bitmapInfo: LongScreenshotPixelBuffer.bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .medium

        var cursorTop = 0
        func drawTopDown(_ image: CGImage, logicalPixelHeight: Int) {
            guard logicalPixelHeight > 0 else { return }
            let drawH = max(1, Int((CGFloat(logicalPixelHeight) * ratio).rounded()))
            let yBottom = outH - cursorTop - drawH
            ctx.draw(image, in: CGRect(x: 0, y: max(0, yBottom), width: outW, height: drawH))
            cursorTop += drawH
        }

        if let header = previewHeaderStrip, header.height > 0 {
            drawTopDown(header, logicalPixelHeight: headerStrip?.height ?? header.height)
        }
        for (idx, strip) in previewBodyStrips.enumerated() {
            let sourceH = idx < committedBodyStrips.count ? committedBodyStrips[idx].height : strip.height
            drawTopDown(strip, logicalPixelHeight: sourceH)
        }
        let vpBottom = frameHeight - stickyBottom
        if vpBottom > frontierTailStartY,
           let tail = frontierFrame.makeDownsampledStripCGImage(rowStart: frontierTailStartY, rowEnd: vpBottom, targetWidth: previewWidth) {
            drawTopDown(tail, logicalPixelHeight: vpBottom - frontierTailStartY)
        }
        if stickyBottom > 0,
           let footer = frontierFrame.makeDownsampledStripCGImage(rowStart: vpBottom, rowEnd: frameHeight, targetWidth: previewWidth) {
            drawTopDown(footer, logicalPixelHeight: stickyBottom)
        }
        // 固定左右侧栏仅在首帧显示一次，下方区域使用侧栏底边背景色纯色填充，避免目录栏重复。
        if totalH > frameHeight {
            let fillBottomH = totalH - stickyBottom - frameHeight
            if fillBottomH > 0 {
                let yBottom = CGFloat(stickyBottom) * ratio
                let drawH = CGFloat(fillBottomH) * ratio
                if stickyLeft > 0, let color = leftSidebarFillColor {
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: 0, y: yBottom, width: CGFloat(stickyLeft) * ratio, height: drawH))
                }
                if stickyRight > 0, let color = rightSidebarFillColor {
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: CGFloat(frameWidth - stickyRight) * ratio, y: yBottom, width: CGFloat(stickyRight) * ratio, height: drawH))
                }
            }
        }

        guard let cg = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cg, size: CGSize(width: CGFloat(outW), height: CGFloat(outH)))
    }

    func composeFinalImage(logicalWidth: CGFloat) -> NSImage? {
        let totalH = totalPixelHeight
        guard totalH > 0, frameWidth > 0 else { return nil }

        guard let ctx = CGContext(
            data: nil,
            width: frameWidth,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: frontierFrame.colorSpace,
            bitmapInfo: LongScreenshotPixelBuffer.bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .none

        var cursorTop = 0
        func drawTopDown(_ image: CGImage) {
            let h = image.height
            guard h > 0 else { return }
            let yBottom = totalH - cursorTop - h
            ctx.draw(image, in: CGRect(x: 0, y: max(0, yBottom), width: frameWidth, height: h))
            cursorTop += h
        }

        if let header = headerStrip, header.height > 0 {
            drawTopDown(header)
        }
        for strip in committedBodyStrips {
            drawTopDown(strip)
        }
        let vpBottom = frameHeight - stickyBottom
        if vpBottom > frontierTailStartY,
           let tail = frontierFrame.makeTightStripCGImage(rowStart: frontierTailStartY, rowEnd: vpBottom) {
            drawTopDown(tail)
        }
        if stickyBottom > 0,
           let footer = frontierFrame.makeTightStripCGImage(rowStart: vpBottom, rowEnd: frameHeight) {
            drawTopDown(footer)
        }
        // 固定左右侧栏仅保留首帧一次，下方区域使用侧栏底边背景色填充。
        if totalH > frameHeight {
            let fillBottomH = totalH - stickyBottom - frameHeight
            if fillBottomH > 0 {
                if stickyLeft > 0, let color = leftSidebarFillColor {
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: 0, y: CGFloat(stickyBottom), width: CGFloat(stickyLeft), height: CGFloat(fillBottomH)))
                }
                if stickyRight > 0, let color = rightSidebarFillColor {
                    ctx.setFillColor(color)
                    ctx.fill(CGRect(x: CGFloat(frameWidth - stickyRight), y: CGFloat(stickyBottom), width: CGFloat(stickyRight), height: CGFloat(fillBottomH)))
                }
            }
        }

        guard let cg = ctx.makeImage() else { return nil }
        let logicalHeight = logicalWidth * CGFloat(cg.height) / CGFloat(cg.width)
        return NSImage(cgImage: cg, size: CGSize(width: logicalWidth, height: logicalHeight))
    }

    func latestSeamPreviewImage() -> NSImage? {
        guard let snap = latestSeamSnapshot else { return nil }
        let logicalW = CGFloat(snap.width) / scale
        let logicalH = CGFloat(snap.height) / scale
        return NSImage(cgImage: snap, size: CGSize(width: logicalW, height: logicalH))
    }

    // MARK: - Private Helpers

    private func applyStickyBounds(top: Int, bottom: Int, left: Int, right: Int, source: LongScreenshotPixelBuffer) {
        let clampedTop = max(0, min(frameHeight / 2, top))
        let clampedBottom = max(0, min(frameHeight / 2, bottom))
        let clampedLeft = max(0, min(frameWidth / 2, left))
        let clampedRight = max(0, min(frameWidth / 2, right))
        stickyTop = clampedTop
        stickyBottom = clampedBottom
        stickyLeft = clampedLeft
        stickyRight = clampedRight
        if clampedLeft > 0 {
            leftSidebarFillColor = sampleSidebarFillColor(in: initialFrameBuffer, xStart: 0, xEnd: clampedLeft, yBottomRow: max(clampedTop, frameHeight - clampedBottom - 2))
        } else {
            leftSidebarFillColor = nil
        }
        if clampedRight > 0 {
            rightSidebarFillColor = sampleSidebarFillColor(in: initialFrameBuffer, xStart: frameWidth - clampedRight, xEnd: frameWidth, yBottomRow: max(clampedTop, frameHeight - clampedBottom - 2))
        } else {
            rightSidebarFillColor = nil
        }
        if committedBodyStrips.isEmpty {
            if clampedTop > 0 {
                headerStrip = source.makeTightStripCGImage(rowStart: 0, rowEnd: clampedTop)
                previewHeaderStrip = source.makeDownsampledStripCGImage(rowStart: 0, rowEnd: clampedTop, targetWidth: previewWidth)
            } else {
                headerStrip = nil
                previewHeaderStrip = nil
            }
        }
        if frontierTailStartY < stickyTop {
            frontierTailStartY = stickyTop
        }
    }

    private func sampleSidebarFillColor(in buffer: LongScreenshotPixelBuffer, xStart: Int, xEnd: Int, yBottomRow: Int) -> CGColor {
        let x0 = max(0, min(buffer.width - 1, xStart))
        let x1 = max(x0 + 1, min(buffer.width, xEnd))
        let y = max(0, min(buffer.height - 1, yBottomRow))
        let sampleX = min(x1 - 1, x0 + (x1 - x0) / 2)
        let off = buffer.pixelOffset(x: sampleX, y: y)
        let b = CGFloat(buffer.bytes[off]) / 255.0
        let g = CGFloat(buffer.bytes[off + 1]) / 255.0
        let r = CGFloat(buffer.bytes[off + 2]) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    private func findBestReferenceMatch(
        against frame: LongScreenshotPixelBuffer,
        stickyTop: Int,
        stickyBottom: Int,
        stickyLeft: Int,
        stickyRight: Int
    ) -> (virtualY: Int, result: LongScreenshotMatchResult)? {
        // 每帧最多尝试 3 个不同参考帧（lastObserved / frontier / 最新独立历史帧），保证 30fps 不掉帧。
        var candidates: [(virtualY: Int, buffer: LongScreenshotPixelBuffer)] = []
        candidates.append(lastObservedFrame)
        if lastObservedFrame.virtualY != maxConfirmedVirtualY {
            candidates.append((maxConfirmedVirtualY, frontierFrame))
        }
        if candidates.count < 3 {
            for entry in recentFrames.reversed() {
                if !candidates.contains(where: { $0.virtualY == entry.virtualY }) {
                    candidates.append(entry)
                    if candidates.count >= 3 { break }
                }
            }
        }

        for (idx, ref) in candidates.enumerated() {
            let (result, diag) = LongScreenshotAlignmentMatcher.matchWithDiagnostics(
                previous: ref.buffer,
                next: frame,
                stickyTop: stickyTop,
                stickyBottom: stickyBottom,
                stickyLeft: stickyLeft,
                stickyRight: stickyRight,
                allowUpward: true
            )
            if idx == 0 {
                lastDiagnostics = diag
            }
            if let result {
                if idx <= 1 || result.confidence >= 0.65 {
                    lastDiagnostics = diag
                    return (ref.virtualY, result)
                }
            }
        }
        return nil
    }

    private func viewportMeanDiff(
        previous: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        vpTop: Int,
        vpBottom: Int
    ) -> Double {
        let top = max(0, vpTop)
        let bottom = min(frameHeight, vpBottom)
        guard bottom > top, previous.width == next.width, previous.height == next.height else { return 1 }
        let activeW = max(1, previous.xRight - previous.xLeft)
        let stepX = max(1, activeW / 48)
        let stepY = max(1, (bottom - top) / 48)
        let bpr = previous.bytesPerRow
        var diffSum = 0
        var samples = 0
        previous.bytes.withUnsafeBufferPointer { pBuf in
            next.bytes.withUnsafeBufferPointer { nBuf in
                guard let pBase = pBuf.baseAddress, let nBase = nBuf.baseAddress else { return }
                var y = top
                while y < bottom {
                    let rowOff = y * bpr
                    var x = previous.xLeft
                    while x < previous.xRight {
                        let i = rowOff + x * 4
                        diffSum += abs(Int(pBase[i]) - Int(nBase[i]))
                            + abs(Int(pBase[i + 1]) - Int(nBase[i + 1]))
                            + abs(Int(pBase[i + 2]) - Int(nBase[i + 2]))
                        samples += 1
                        x += stepX
                    }
                    y += stepY
                }
            }
        }
        guard samples > 0 else { return 1 }
        return Double(diffSum) / Double(samples * 3 * 255)
    }

    private func updateObserved(virtualY: Int, buffer: LongScreenshotPixelBuffer) {
        lastObservedFrame = (virtualY, buffer)
        if let idx = recentFrames.firstIndex(where: { $0.virtualY == virtualY }) {
            recentFrames[idx] = (virtualY, buffer)
        } else {
            recentFrames.append((virtualY, buffer))
            if recentFrames.count > Self.maxRecentFrames {
                recentFrames.removeFirst(recentFrames.count - Self.maxRecentFrames)
            }
        }
    }

    private func recordVelocity(timestamp: TimeInterval, dy: Int) {
        recentVelocity.append((timestamp, dy))
        if recentVelocity.count > 4 {
            recentVelocity.removeFirst(recentVelocity.count - 4)
        }
    }

    private func hasSteadyLowVelocity(vpHeight: Int) -> Bool {
        guard recentVelocity.count >= 3 else { return false }
        let threshold = Int(Double(vpHeight) * 0.25)
        return recentVelocity.allSatisfy { $0.dy <= threshold }
    }

    private func captureCheckpoint() -> UndoCheckpoint {
        UndoCheckpoint(
            committedBodyStripCount: committedBodyStrips.count,
            previewBodyStripCount: previewBodyStrips.count,
            frontierFrame: frontierFrame,
            frontierTailStartY: frontierTailStartY,
            stickyTop: stickyTop,
            stickyBottom: stickyBottom,
            stickyLeft: stickyLeft,
            stickyRight: stickyRight,
            headerStrip: headerStrip,
            previewHeaderStrip: previewHeaderStrip,
            maxConfirmedVirtualY: maxConfirmedVirtualY,
            currentVirtualY: currentVirtualY,
            committedBodyHeight: committedBodyHeight,
            latestSeamSnapshot: latestSeamSnapshot,
            lastAddedRangePixels: lastAddedRangePixels
        )
    }

    private func pushCheckpoint(_ checkpoint: UndoCheckpoint) {
        undoStack.append(checkpoint)
        if undoStack.count > Self.maxUndoCheckpoints {
            undoStack.removeFirst(undoStack.count - Self.maxUndoCheckpoints)
        }
    }

    private func restoreCheckpoint(_ checkpoint: UndoCheckpoint) {
        if committedBodyStrips.count > checkpoint.committedBodyStripCount {
            committedBodyStrips.removeLast(committedBodyStrips.count - checkpoint.committedBodyStripCount)
        }
        if previewBodyStrips.count > checkpoint.previewBodyStripCount {
            previewBodyStrips.removeLast(previewBodyStrips.count - checkpoint.previewBodyStripCount)
        }
        frontierFrame = checkpoint.frontierFrame
        frontierTailStartY = checkpoint.frontierTailStartY
        stickyTop = checkpoint.stickyTop
        stickyBottom = checkpoint.stickyBottom
        stickyLeft = checkpoint.stickyLeft
        stickyRight = checkpoint.stickyRight
        headerStrip = checkpoint.headerStrip
        previewHeaderStrip = checkpoint.previewHeaderStrip
        maxConfirmedVirtualY = checkpoint.maxConfirmedVirtualY
        currentVirtualY = checkpoint.currentVirtualY
        committedBodyHeight = checkpoint.committedBodyHeight
        latestSeamSnapshot = checkpoint.latestSeamSnapshot
        lastAddedRangePixels = checkpoint.lastAddedRangePixels
    }

    private func makeSeamSnapshot(
        frontier: LongScreenshotPixelBuffer,
        next: LongScreenshotPixelBuffer,
        shift: Int,
        seamRow: Int,
        vpTop: Int,
        vpBottom: Int
    ) -> CGImage? {
        let halfH = min(70, max(24, Int(44.0 * scale)))
        let topStartInFrontier = max(vpTop, seamRow + shift - halfH)
        let topEndInFrontier = min(vpBottom, seamRow + shift)
        let botStartInNext = max(vpTop, seamRow)
        let botEndInNext = min(vpBottom, seamRow + halfH)
        let topH = max(0, topEndInFrontier - topStartInFrontier)
        let botH = max(0, botEndInNext - botStartInNext)
        let snapH = topH + botH
        guard snapH > 0,
              let ctx = CGContext(
                  data: nil,
                  width: frameWidth,
                  height: snapH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: frontier.colorSpace,
                  bitmapInfo: LongScreenshotPixelBuffer.bitmapInfo
              ) else { return nil }
        ctx.interpolationQuality = .none
        if topH > 0, let topCG = frontier.makeTightStripCGImage(rowStart: topStartInFrontier, rowEnd: topEndInFrontier) {
            ctx.draw(topCG, in: CGRect(x: 0, y: botH, width: frameWidth, height: topH))
        }
        if botH > 0, let botCG = next.makeTightStripCGImage(rowStart: botStartInNext, rowEnd: botEndInNext) {
            ctx.draw(botCG, in: CGRect(x: 0, y: 0, width: frameWidth, height: botH))
        }
        latestSeamRowInSnapshot = topH
        return ctx.makeImage()
    }

    private func makeStepResult(
        didAppend: Bool,
        messageKey: String,
        didUndo: Bool = false
    ) -> LongCaptureStepResult {
        let totalH = totalPixelHeight
        let normRange: ClosedRange<CGFloat>?
        if let range = lastAddedRangePixels, totalH > 0 {
            let start = max(0, min(1, CGFloat(range.lowerBound) / CGFloat(totalH)))
            let end = max(start, min(1, CGFloat(range.upperBound) / CGFloat(totalH)))
            normRange = start...end
        } else {
            normRange = nil
        }
        return LongCaptureStepResult(
            status: status,
            totalPixelSize: CGSize(width: CGFloat(frameWidth), height: CGFloat(totalH)),
            canUndoBatch: !undoStack.isEmpty,
            didAppend: didAppend,
            appendSequence: appendSequence,
            lastAddedRangeNormalized: normRange,
            latestSeamPreview: latestSeamPreviewImage(),
            latestSeamShiftPixels: nil,
            statusMessageKey: messageKey,
            didUndo: didUndo
        )
    }
}
